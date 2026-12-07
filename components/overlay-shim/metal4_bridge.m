#import "metal4_bridge.h"
#import "metal3_trigger.h"
#import "objc_hook.h"
#import "overlay_limits.h"
#import "overlay_log.h"
#import "ptr_ring.h"

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <time.h>

typedef struct {
    const void *device_ptr;
    id<MTLCommandQueue> mtl3_queue;
    id<MTLSharedEvent> shared_event;
    os_unfair_lock signal_lock;
    uint64_t next_value;
} bridge_device_t;

enum {
    DRAWABLE_SLOT_PRESENT = 0,
    DRAWABLE_SLOT_PRESENT_AT_TIME = 1,
    DRAWABLE_SLOT_PRESENT_AFTER_MIN = 2,
};

static os_unfair_lock g_bridge_lock = OS_UNFAIR_LOCK_INIT;
static bridge_device_t g_devices[GLUON_MAX_BRIDGE_DEVICES];
static size_t g_device_count = 0;
static atomic_bool g_logged_device_full = false;

static GluonPtrRingEntry g_bridged_storage[GLUON_BRIDGED_RING_SIZE];
static GluonPtrRing g_bridged_ring;
static atomic_bool g_logged_bridged_evict = false;

static GluonClassHookEntry g_drawable_storage[GLUON_MAX_HOOKED_CLASSES];
static GluonClassHookTable g_drawable_table;
static atomic_size_t g_drawable_hook_count = 0;
static atomic_bool g_logged_drawable_full = false;

static SEL g_sel_signal_drawable = NULL;
static SEL g_sel_signal_event = NULL;
static _Atomic(uintptr_t) g_orig_signal_drawable = 0;
static atomic_bool g_logged_first_bridge = false;

static void record_bridged_drawable(const void *drawable_ptr)
{
    if (drawable_ptr == NULL) return;
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    os_unfair_lock_lock(&g_bridge_lock);
    if (g_bridged_ring.entries == NULL) {
        gluon_ptr_ring_init(&g_bridged_ring, g_bridged_storage, GLUON_BRIDGED_RING_SIZE);
    }
    bool evicted = gluon_ptr_ring_upsert(&g_bridged_ring, drawable_ptr, 1, now);
    os_unfair_lock_unlock(&g_bridge_lock);
    if (evicted) {
        gluon_overlay_log_overflow_once(&g_logged_bridged_evict, "metal4: bridged drawable ring",
                                        GLUON_BRIDGED_RING_SIZE);
    }
}

static bool consume_bridged_drawable(const void *drawable_ptr)
{
    if (drawable_ptr == NULL) return false;
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    os_unfair_lock_lock(&g_bridge_lock);
    bool found = gluon_ptr_ring_consume(&g_bridged_ring, drawable_ptr, now, GLUON_BRIDGED_EVICT_NS, NULL);
    os_unfair_lock_unlock(&g_bridge_lock);
    return found;
}

static void hooked_present(id self, SEL _cmd, IMP orig)
{
    if (consume_bridged_drawable((__bridge const void *)self)) return;
    ((void (*)(id, SEL))orig)(self, _cmd);
}

static void hooked_present_at_time(id self, SEL _cmd, CFTimeInterval time, IMP orig)
{
    if (consume_bridged_drawable((__bridge const void *)self)) return;
    ((void (*)(id, SEL, CFTimeInterval))orig)(self, _cmd, time);
}

static void hooked_present_after_min(id self, SEL _cmd, CFTimeInterval duration, IMP orig)
{
    if (consume_bridged_drawable((__bridge const void *)self)) return;
    ((void (*)(id, SEL, CFTimeInterval))orig)(self, _cmd, duration);
}

static IMP make_present_hook(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    return imp_implementationWithBlock(^(id self) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        if (orig != NULL) hooked_present(self, sel, orig);
    });
}

static IMP make_present_at_time_hook(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    return imp_implementationWithBlock(^(id self, CFTimeInterval time) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        if (orig != NULL) hooked_present_at_time(self, sel, time, orig);
    });
}

static IMP make_present_after_min_hook(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    return imp_implementationWithBlock(^(id self, CFTimeInterval duration) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        if (orig != NULL) hooked_present_after_min(self, sel, duration, orig);
    });
}

bool gluon_metal4_ensure_drawable_hooked(id drawable)
{
    if (drawable == nil) return false;
    Class cls = object_getClass(drawable);
    if (cls == Nil) return false;

    const void *cls_ptr = (__bridge const void *)cls;
    size_t count = atomic_load_explicit(&g_drawable_hook_count, memory_order_acquire);
    GluonClassHookOutcome cached_outcome = GLUON_CLASS_HOOK_UNDECIDED;
    if (gluon_class_hook_lookup_published(g_drawable_storage, count, cls_ptr, &cached_outcome)) {
        return cached_outcome == GLUON_CLASS_HOOK_OK;
    }
    if (count >= GLUON_MAX_HOOKED_CLASSES) {
        gluon_overlay_log_overflow_once(&g_logged_drawable_full, "metal4: drawable class table",
                                        GLUON_MAX_HOOKED_CLASSES);
        return false;
    }

    os_unfair_lock_lock(&g_bridge_lock);
    if (g_drawable_table.entries == NULL) {
        gluon_class_hook_table_init(&g_drawable_table, g_drawable_storage, GLUON_MAX_HOOKED_CLASSES);
    }
    const GluonObjcClassHookSpec specs[] = {
        {@selector(present), make_present_hook, DRAWABLE_SLOT_PRESENT},
        {@selector(presentAtTime:), make_present_at_time_hook, DRAWABLE_SLOT_PRESENT_AT_TIME},
        {@selector(presentAfterMinimumDuration:), make_present_after_min_hook, DRAWABLE_SLOT_PRESENT_AFTER_MIN},
    };
    bool overflow = false;
    bool ok = gluon_objc_hook_class_slots_all(&g_drawable_table, cls, specs, 3, &overflow);
    atomic_store_explicit(&g_drawable_hook_count, g_drawable_table.count, memory_order_release);
    os_unfair_lock_unlock(&g_bridge_lock);
    if (overflow) {
        gluon_overlay_log_overflow_once(&g_logged_drawable_full, "metal4: drawable class table",
                                        GLUON_MAX_HOOKED_CLASSES);
    }
    return ok;
}

static bridge_device_t *get_or_create_bridge_device(id<MTLDevice> device)
{
    if (device == nil) return NULL;
    const void *dev_ptr = (__bridge const void *)device;

    os_unfair_lock_lock(&g_bridge_lock);
    for (size_t i = 0; i < g_device_count; i++) {
        if (g_devices[i].device_ptr == dev_ptr) {
            bridge_device_t *found = &g_devices[i];
            os_unfair_lock_unlock(&g_bridge_lock);
            return found;
        }
    }
    bool full = (g_device_count >= GLUON_MAX_BRIDGE_DEVICES);
    os_unfair_lock_unlock(&g_bridge_lock);

    if (full) {
        gluon_overlay_log_overflow_once(&g_logged_device_full, "metal4: bridge device table",
                                        GLUON_MAX_BRIDGE_DEVICES);
        return NULL;
    }

    id<MTLCommandQueue> q3 = [device newCommandQueue];
    id<MTLSharedEvent> ev = [device newSharedEvent];
    if (q3 == nil || ev == nil) return NULL;

    os_unfair_lock_lock(&g_bridge_lock);
    for (size_t i = 0; i < g_device_count; i++) {
        if (g_devices[i].device_ptr == dev_ptr) {
            bridge_device_t *found = &g_devices[i];
            os_unfair_lock_unlock(&g_bridge_lock);
            return found;
        }
    }
    if (g_device_count >= GLUON_MAX_BRIDGE_DEVICES) {
        os_unfair_lock_unlock(&g_bridge_lock);
        gluon_overlay_log_overflow_once(&g_logged_device_full, "metal4: bridge device table",
                                        GLUON_MAX_BRIDGE_DEVICES);
        return NULL;
    }

    size_t idx = g_device_count++;
    g_devices[idx].device_ptr = dev_ptr;
    g_devices[idx].mtl3_queue = q3;
    g_devices[idx].shared_event = ev;
    g_devices[idx].signal_lock = OS_UNFAIR_LOCK_INIT;
    g_devices[idx].next_value = 0;
    bridge_device_t *created = &g_devices[idx];
    os_unfair_lock_unlock(&g_bridge_lock);
    return created;
}

static void call_orig_signal_drawable(id self, SEL _cmd, id drawable)
{
    IMP orig = (IMP)atomic_load_explicit(&g_orig_signal_drawable, memory_order_acquire);
    if (orig != NULL) ((void (*)(id, SEL, id))orig)(self, _cmd, drawable);
}

static void hooked_signal_drawable(id self, SEL _cmd, id drawable)
{
    if (drawable == nil || ![drawable conformsToProtocol:@protocol(CAMetalDrawable)]) {
        call_orig_signal_drawable(self, _cmd, drawable);
        return;
    }

    id<CAMetalDrawable> metal_drawable = (id<CAMetalDrawable>)drawable;
    bridge_device_t *dev = get_or_create_bridge_device(metal_drawable.texture.device);
    if (dev == NULL) {
        call_orig_signal_drawable(self, _cmd, drawable);
        return;
    }

    if (!gluon_metal4_ensure_drawable_hooked(drawable)) {
        call_orig_signal_drawable(self, _cmd, drawable);
        return;
    }
    gluon_overlay_ensure_metal3_hooks_if_needed();

    os_unfair_lock_lock(&dev->signal_lock);
    uint64_t event_val = ++dev->next_value;
    ((void (*)(id, SEL, id, uint64_t))objc_msgSend)(self, g_sel_signal_event, dev->shared_event, event_val);
    os_unfair_lock_unlock(&dev->signal_lock);

    id<MTLCommandBuffer> cb = [dev->mtl3_queue commandBuffer];
    if (cb != nil) {
        [cb encodeWaitForEvent:dev->shared_event value:event_val];
        record_bridged_drawable((__bridge const void *)drawable);
        [cb presentDrawable:metal_drawable];
        [cb commit];
        if (!atomic_exchange(&g_logged_first_bridge, true)) {
            gluon_overlay_log("metal4: bridged first signalDrawable to Metal 3 presentDrawable");
        }
        return;
    }

    call_orig_signal_drawable(self, _cmd, drawable);
}

static Class find_mtl4_queue_class(void)
{
    SEL sel_new_q4 = sel_registerName("newMTL4CommandQueue");
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (device != nil && [device respondsToSelector:sel_new_q4]) {
        void *raw = ((void *(*)(id, SEL))objc_msgSend)(device, sel_new_q4);
        id q4 = raw != NULL ? CFBridgingRelease(raw) : nil;
        if (q4 != nil) return [q4 class];
    }
    return objc_getClass("_MTL4CommandQueue");
}

void gluon_overlay_install_metal4_bridge(void)
{
    g_sel_signal_drawable = sel_registerName("signalDrawable:");
    g_sel_signal_event = sel_registerName("signalEvent:value:");

    Class q4_class = find_mtl4_queue_class();
    if (q4_class == Nil) {
        gluon_overlay_log("metal4: MTL4CommandQueue unavailable; bridge disabled");
        return;
    }
    if (class_getInstanceMethod(q4_class, g_sel_signal_event) == NULL ||
        !gluon_objc_hook_atomic(q4_class, g_sel_signal_drawable, (IMP)hooked_signal_drawable,
                                &g_orig_signal_drawable)) {
        gluon_overlay_log("metal4: signalDrawable:/signalEvent:value: missing on %s", class_getName(q4_class));
        return;
    }
    gluon_overlay_log("metal4: hooked signalDrawable: on %s", class_getName(q4_class));
}
