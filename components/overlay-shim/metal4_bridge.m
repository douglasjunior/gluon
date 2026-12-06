#import "metal4_bridge.h"
#import "overlay_log.h"

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>

#define MAX_BRIDGE_DEVICES 8
#define BRIDGED_RING_SIZE 16

typedef struct {
    const void *device_ptr;
    id<MTLCommandQueue> mtl3_queue;
    id<MTLSharedEvent> shared_event;
    uint64_t next_value;
} bridge_device_t;

static os_unfair_lock g_bridge_lock = OS_UNFAIR_LOCK_INIT;
static bridge_device_t g_devices[MAX_BRIDGE_DEVICES];
static size_t g_device_count = 0;

static const void *g_bridged_drawables[BRIDGED_RING_SIZE];
static size_t g_bridged_head = 0;

static SEL g_sel_signal_drawable = NULL;
static SEL g_sel_signal_event = NULL;
static IMP g_orig_signal_drawable = NULL;

static IMP g_orig_present = NULL;
static IMP g_orig_present_at_time = NULL;
static IMP g_orig_present_after_min = NULL;
static bool g_drawable_hooked = false;
static atomic_bool g_logged_first_bridge = false;

static void record_bridged_drawable(const void *drawable_ptr)
{
    os_unfair_lock_lock(&g_bridge_lock);
    g_bridged_drawables[g_bridged_head % BRIDGED_RING_SIZE] = drawable_ptr;
    g_bridged_head++;
    os_unfair_lock_unlock(&g_bridge_lock);
}

static bool consume_bridged_drawable(const void *drawable_ptr)
{
    if (drawable_ptr == NULL) {
        return false;
    }
    os_unfair_lock_lock(&g_bridge_lock);
    for (size_t i = 0; i < BRIDGED_RING_SIZE; i++) {
        if (g_bridged_drawables[i] == drawable_ptr) {
            g_bridged_drawables[i] = NULL;
            os_unfair_lock_unlock(&g_bridge_lock);
            return true;
        }
    }
    os_unfair_lock_unlock(&g_bridge_lock);
    return false;
}

static void hooked_present(id self, SEL _cmd)
{
    if (consume_bridged_drawable((__bridge const void *)self)) {
        return;
    }
    if (g_orig_present != NULL) {
        ((void (*)(id, SEL))g_orig_present)(self, _cmd);
    }
}

static void hooked_present_at_time(id self, SEL _cmd, CFTimeInterval time)
{
    if (consume_bridged_drawable((__bridge const void *)self)) {
        return;
    }
    if (g_orig_present_at_time != NULL) {
        ((void (*)(id, SEL, CFTimeInterval))g_orig_present_at_time)(self, _cmd, time);
    }
}

static void hooked_present_after_min(id self, SEL _cmd, CFTimeInterval duration)
{
    if (consume_bridged_drawable((__bridge const void *)self)) {
        return;
    }
    if (g_orig_present_after_min != NULL) {
        ((void (*)(id, SEL, CFTimeInterval))g_orig_present_after_min)(self, _cmd, duration);
    }
}

static void ensure_drawable_hooked(id drawable)
{
    os_unfair_lock_lock(&g_bridge_lock);
    if (g_drawable_hooked || drawable == nil) {
        os_unfair_lock_unlock(&g_bridge_lock);
        return;
    }
    g_drawable_hooked = true;
    Class cls = [drawable class];

    Method m_present = class_getInstanceMethod(cls, @selector(present));
    if (m_present != NULL) {
        g_orig_present = method_setImplementation(m_present, (IMP)hooked_present);
    }
    Method m_time = class_getInstanceMethod(cls, @selector(presentAtTime:));
    if (m_time != NULL) {
        g_orig_present_at_time = method_setImplementation(m_time, (IMP)hooked_present_at_time);
    }
    Method m_min = class_getInstanceMethod(cls, @selector(presentAfterMinimumDuration:));
    if (m_min != NULL) {
        g_orig_present_after_min = method_setImplementation(m_min, (IMP)hooked_present_after_min);
    }
    os_unfair_lock_unlock(&g_bridge_lock);
}

static bool next_bridge_for_device(
    id<MTLDevice> device,
    id<MTLCommandQueue> __autoreleasing *out_queue,
    id<MTLSharedEvent> __autoreleasing *out_event,
    uint64_t *out_value)
{
    if (device == nil) {
        return false;
    }
    const void *dev_ptr = (__bridge const void *)device;

    os_unfair_lock_lock(&g_bridge_lock);
    for (size_t i = 0; i < g_device_count; i++) {
        if (g_devices[i].device_ptr == dev_ptr) {
            g_devices[i].next_value++;
            *out_queue = g_devices[i].mtl3_queue;
            *out_event = g_devices[i].shared_event;
            *out_value = g_devices[i].next_value;
            os_unfair_lock_unlock(&g_bridge_lock);
            return (*out_queue != nil && *out_event != nil);
        }
    }

    if (g_device_count >= MAX_BRIDGE_DEVICES) {
        os_unfair_lock_unlock(&g_bridge_lock);
        return false;
    }

    id<MTLCommandQueue> q3 = [device newCommandQueue];
    id<MTLSharedEvent> ev = [device newSharedEvent];
    if (q3 == nil || ev == nil) {
        os_unfair_lock_unlock(&g_bridge_lock);
        return false;
    }

    size_t idx = g_device_count++;
    g_devices[idx].device_ptr = dev_ptr;
    g_devices[idx].mtl3_queue = q3;
    g_devices[idx].shared_event = ev;
    g_devices[idx].next_value = 1;

    *out_queue = q3;
    *out_event = ev;
    *out_value = 1;
    os_unfair_lock_unlock(&g_bridge_lock);
    return true;
}

static void hooked_signal_drawable(id self, SEL _cmd, id drawable)
{
    if (drawable == nil || ![drawable conformsToProtocol:@protocol(CAMetalDrawable)]) {
        if (g_orig_signal_drawable != NULL) {
            ((void (*)(id, SEL, id))g_orig_signal_drawable)(self, _cmd, drawable);
        }
        return;
    }

    id<CAMetalDrawable> metal_drawable = (id<CAMetalDrawable>)drawable;
    id<MTLDevice> device = metal_drawable.texture.device;
    id<MTLCommandQueue> mtl3_queue = nil;
    id<MTLSharedEvent> shared_event = nil;
    uint64_t event_val = 0;

    if (!next_bridge_for_device(device, &mtl3_queue, &shared_event, &event_val)) {
        if (g_orig_signal_drawable != NULL) {
            ((void (*)(id, SEL, id))g_orig_signal_drawable)(self, _cmd, drawable);
        }
        return;
    }

    ensure_drawable_hooked(drawable);

    /* Signal the shared event on the Metal 4 queue, then wait + present on a Metal 3 command buffer
     * so gameoverlayrenderer.dylib's presentDrawable: swizzle composites the overlay onto the frame. */
    ((void (*)(id, SEL, id, uint64_t))objc_msgSend)(self, g_sel_signal_event, shared_event, event_val);

    id<MTLCommandBuffer> cb = [mtl3_queue commandBuffer];
    if (cb != nil) {
        [cb encodeWaitForEvent:shared_event value:event_val];
        [cb presentDrawable:metal_drawable];
        [cb commit];
        record_bridged_drawable((__bridge const void *)drawable);
        if (!atomic_exchange(&g_logged_first_bridge, true)) {
            gluon_overlay_log("metal4: bridged first signalDrawable to Metal 3 presentDrawable");
        }
        return;
    }

    if (g_orig_signal_drawable != NULL) {
        ((void (*)(id, SEL, id))g_orig_signal_drawable)(self, _cmd, drawable);
    }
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

    g_orig_signal_drawable = method_setImplementation(m_sig, (IMP)hooked_signal_drawable);
    gluon_overlay_log("metal4: hooked signalDrawable: on %s", class_getName(q4_class));
}
