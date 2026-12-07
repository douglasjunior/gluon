#import "metal4_bridge.h"
#import "overlay_log.h"

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <time.h>

#define MAX_BRIDGE_DEVICES 8
#define BRIDGED_RING_SIZE 16
#define MAX_HOOKED_DRAWABLE_CLASSES 16
#define BRIDGED_EVICT_NS 500000000ULL

typedef struct {
    const void *device_ptr;
    id<MTLCommandQueue> mtl3_queue;
    id<MTLSharedEvent> shared_event;
    os_unfair_lock signal_lock;
    uint64_t next_value;
} bridge_device_t;

typedef struct {
    const void *drawable_ptr;
    uint64_t timestamp_ns;
} bridged_drawable_t;

typedef struct {
    Class cls;
    IMP orig_present;
    IMP orig_present_at_time;
    IMP orig_present_after_min;
} drawable_hook_t;

static os_unfair_lock g_bridge_lock = OS_UNFAIR_LOCK_INIT;
static bridge_device_t g_devices[MAX_BRIDGE_DEVICES];
static size_t g_device_count = 0;

static bridged_drawable_t g_bridged_drawables[BRIDGED_RING_SIZE];
static size_t g_bridged_head = 0;

static drawable_hook_t g_drawable_hooks[MAX_HOOKED_DRAWABLE_CLASSES];
static atomic_size_t g_drawable_hook_count = 0;

static SEL g_sel_signal_drawable = NULL;
static SEL g_sel_signal_event = NULL;
static _Atomic(uintptr_t) g_orig_signal_drawable = 0;
static atomic_bool g_logged_first_bridge = false;

static void record_bridged_drawable(const void *drawable_ptr)
{
    if (drawable_ptr == NULL) {
        return;
    }
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    os_unfair_lock_lock(&g_bridge_lock);
    for (size_t i = 0; i < BRIDGED_RING_SIZE; i++) {
        if (g_bridged_drawables[i].drawable_ptr == drawable_ptr) {
            g_bridged_drawables[i].timestamp_ns = now;
            os_unfair_lock_unlock(&g_bridge_lock);
            return;
        }
    }
    size_t slot = g_bridged_head % BRIDGED_RING_SIZE;
    g_bridged_drawables[slot].drawable_ptr = drawable_ptr;
    g_bridged_drawables[slot].timestamp_ns = now;
    g_bridged_head++;
    os_unfair_lock_unlock(&g_bridge_lock);
}

static bool consume_bridged_drawable(const void *drawable_ptr)
{
    if (drawable_ptr == NULL) {
        return false;
    }
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    bool found = false;

    os_unfair_lock_lock(&g_bridge_lock);
    for (size_t i = 0; i < BRIDGED_RING_SIZE; i++) {
        const void *ptr = g_bridged_drawables[i].drawable_ptr;
        if (ptr == NULL) {
            continue;
        }
        if ((now - g_bridged_drawables[i].timestamp_ns) > BRIDGED_EVICT_NS) {
            g_bridged_drawables[i].drawable_ptr = NULL;
            continue;
        }
        if (ptr == drawable_ptr) {
            g_bridged_drawables[i].drawable_ptr = NULL;
            found = true;
            break;
        }
    }
    os_unfair_lock_unlock(&g_bridge_lock);
    return found;
}

static IMP lookup_drawable_orig(Class cls, size_t offset)
{
    size_t count = atomic_load_explicit(&g_drawable_hook_count, memory_order_acquire);
    if (count == 1 && g_drawable_hooks[0].cls == cls) {
        return *(const IMP *)((const char *)&g_drawable_hooks[0] + offset);
    }

    os_unfair_lock_lock(&g_bridge_lock);
    count = atomic_load_explicit(&g_drawable_hook_count, memory_order_relaxed);
    for (Class c = cls; c != Nil; c = class_getSuperclass(c)) {
        for (size_t i = 0; i < count; i++) {
            if (g_drawable_hooks[i].cls == c) {
                IMP imp = *(const IMP *)((const char *)&g_drawable_hooks[i] + offset);
                os_unfair_lock_unlock(&g_bridge_lock);
                return imp;
            }
        }
    }
    os_unfair_lock_unlock(&g_bridge_lock);
    return NULL;
}

static void hooked_present(id self, SEL _cmd)
{
    if (consume_bridged_drawable((__bridge const void *)self)) {
        return;
    }
    IMP orig = lookup_drawable_orig(object_getClass(self), offsetof(drawable_hook_t, orig_present));
    if (orig != NULL) {
        ((void (*)(id, SEL))orig)(self, _cmd);
    }
}

static void hooked_present_at_time(id self, SEL _cmd, CFTimeInterval time)
{
    if (consume_bridged_drawable((__bridge const void *)self)) {
        return;
    }
    IMP orig = lookup_drawable_orig(object_getClass(self), offsetof(drawable_hook_t, orig_present_at_time));
    if (orig != NULL) {
        ((void (*)(id, SEL, CFTimeInterval))orig)(self, _cmd, time);
    }
}

static void hooked_present_after_min(id self, SEL _cmd, CFTimeInterval duration)
{
    if (consume_bridged_drawable((__bridge const void *)self)) {
        return;
    }
    IMP orig = lookup_drawable_orig(object_getClass(self), offsetof(drawable_hook_t, orig_present_after_min));
    if (orig != NULL) {
        ((void (*)(id, SEL, CFTimeInterval))orig)(self, _cmd, duration);
    }
}

static void install_method_hook(Class cls, SEL sel, IMP hook_imp, IMP *out_orig)
{
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) {
        return;
    }
    IMP orig = method_getImplementation(m);
    if (orig == hook_imp) {
        return;
    }
    *out_orig = orig;
    if (!class_addMethod(cls, sel, hook_imp, method_getTypeEncoding(m))) {
        method_setImplementation(m, hook_imp);
    }
}

static void ensure_drawable_hooked(id drawable)
{
    if (drawable == nil) {
        return;
    }
    Class cls = object_getClass(drawable);
    if (cls == Nil) {
        return;
    }

    size_t count = atomic_load_explicit(&g_drawable_hook_count, memory_order_acquire);
    if (count == 1 && g_drawable_hooks[0].cls == cls) {
        return;
    }

    os_unfair_lock_lock(&g_bridge_lock);
    count = atomic_load_explicit(&g_drawable_hook_count, memory_order_relaxed);
    for (size_t i = 0; i < count; i++) {
        if (g_drawable_hooks[i].cls == cls) {
            os_unfair_lock_unlock(&g_bridge_lock);
            return;
        }
    }
    if (count >= MAX_HOOKED_DRAWABLE_CLASSES) {
        os_unfair_lock_unlock(&g_bridge_lock);
        return;
    }

    drawable_hook_t *slot = &g_drawable_hooks[count];
    slot->cls = cls;
    slot->orig_present = NULL;
    slot->orig_present_at_time = NULL;
    slot->orig_present_after_min = NULL;
    atomic_store_explicit(&g_drawable_hook_count, count + 1, memory_order_release);

    install_method_hook(cls, @selector(present), (IMP)hooked_present, &slot->orig_present);
    install_method_hook(cls, @selector(presentAtTime:), (IMP)hooked_present_at_time, &slot->orig_present_at_time);
    install_method_hook(
        cls,
        @selector(presentAfterMinimumDuration:),
        (IMP)hooked_present_after_min,
        &slot->orig_present_after_min);
    os_unfair_lock_unlock(&g_bridge_lock);
}

static bridge_device_t *get_or_create_bridge_device(id<MTLDevice> device)
{
    if (device == nil) {
        return NULL;
    }
    const void *dev_ptr = (__bridge const void *)device;

    os_unfair_lock_lock(&g_bridge_lock);
    for (size_t i = 0; i < g_device_count; i++) {
        if (g_devices[i].device_ptr == dev_ptr) {
            bridge_device_t *found = &g_devices[i];
            os_unfair_lock_unlock(&g_bridge_lock);
            return found;
        }
    }
    bool full = (g_device_count >= MAX_BRIDGE_DEVICES);
    os_unfair_lock_unlock(&g_bridge_lock);

    if (full) {
        return NULL;
    }

    /* Allocate Metal objects outside g_bridge_lock. */
    id<MTLCommandQueue> q3 = [device newCommandQueue];
    id<MTLSharedEvent> ev = [device newSharedEvent];
    if (q3 == nil || ev == nil) {
        return NULL;
    }

    os_unfair_lock_lock(&g_bridge_lock);
    for (size_t i = 0; i < g_device_count; i++) {
        if (g_devices[i].device_ptr == dev_ptr) {
            bridge_device_t *found = &g_devices[i];
            os_unfair_lock_unlock(&g_bridge_lock);
            return found;
        }
    }
    if (g_device_count >= MAX_BRIDGE_DEVICES) {
        os_unfair_lock_unlock(&g_bridge_lock);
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
    if (orig != NULL) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, drawable);
    }
}

static void hooked_signal_drawable(id self, SEL _cmd, id drawable)
{
    if (drawable == nil || ![drawable conformsToProtocol:@protocol(CAMetalDrawable)]) {
        call_orig_signal_drawable(self, _cmd, drawable);
        return;
    }

    id<CAMetalDrawable> metal_drawable = (id<CAMetalDrawable>)drawable;
    id<MTLDevice> device = metal_drawable.texture.device;
    bridge_device_t *dev = get_or_create_bridge_device(device);
    if (dev == NULL) {
        call_orig_signal_drawable(self, _cmd, drawable);
        return;
    }

    ensure_drawable_hooked(drawable);
    gluon_overlay_ensure_metal3_hooks_if_needed();

    /* Keep signal value assignment and signalEvent:value: ordered per device. */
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
        if (q4 != nil) {
            return [q4 class];
        }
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

    Method m_sig = class_getInstanceMethod(q4_class, g_sel_signal_drawable);
    Method m_ev = class_getInstanceMethod(q4_class, g_sel_signal_event);
    if (m_sig == NULL || m_ev == NULL) {
        gluon_overlay_log("metal4: signalDrawable:/signalEvent:value: missing on %s", class_getName(q4_class));
        return;
    }

    IMP orig = method_getImplementation(m_sig);
    if (orig != (IMP)hooked_signal_drawable) {
        atomic_store_explicit(&g_orig_signal_drawable, (uintptr_t)orig, memory_order_release);
        if (!class_addMethod(q4_class, g_sel_signal_drawable, (IMP)hooked_signal_drawable, method_getTypeEncoding(m_sig))) {
            method_setImplementation(m_sig, (IMP)hooked_signal_drawable);
        }
    }
    gluon_overlay_log("metal4: hooked signalDrawable: on %s", class_getName(q4_class));
}
