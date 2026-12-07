#import "input_block.h"
#import "interpose.h"
#import "metal4_bridge.h"
#import "opengl_present.h"
#import "overlay_log.h"
#import "overlay_policy.h"
#import "pipeline_variants.h"

#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>

static atomic_bool g_installed = false;
static atomic_bool g_metal3_checked = false;
static os_unfair_lock g_metal3_lock = OS_UNFAIR_LOCK_INIT;
static _Atomic(uintptr_t) g_orig_pre_present_drawable = 0;

typedef enum {
    METAL3_UNAVAILABLE = 0,
    METAL3_HOOKS_ABSENT = 1,
    METAL3_HOOKS_PRESENT = 2,
} metal3_hook_state_t;

@interface GluonOverlayMetalHookTrigger : NSObject
- (instancetype)steammetalhook_init;
@end

@implementation GluonOverlayMetalHookTrigger
- (instancetype)steammetalhook_init
{
    return self;
}
@end

static metal3_hook_state_t metal3_overlay_hooks_present(void)
{
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [dev newCommandQueue];
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    if (cb == nil) {
        return METAL3_UNAVAILABLE;
    }
    SEL sel = sel_registerName("steamoverlay_presentDrawable:");
    return class_getInstanceMethod([cb class], sel) != NULL ? METAL3_HOOKS_PRESENT : METAL3_HOOKS_ABSENT;
}

void gluon_overlay_ensure_metal3_hooks_if_needed(void)
{
    if (atomic_load_explicit(&g_metal3_checked, memory_order_acquire)) {
        return;
    }

    os_unfair_lock_lock(&g_metal3_lock);
    if (atomic_load_explicit(&g_metal3_checked, memory_order_relaxed)) {
        os_unfair_lock_unlock(&g_metal3_lock);
        return;
    }

    metal3_hook_state_t state = metal3_overlay_hooks_present();
    if (state == METAL3_UNAVAILABLE) {
        atomic_store_explicit(&g_metal3_checked, true, memory_order_release);
        os_unfair_lock_unlock(&g_metal3_lock);
        gluon_overlay_log("metal3: Metal unavailable; late Metal hook skipped");
        return;
    }

    bool gl_seen = gluon_overlay_opengl_present_seen();
    if (!gluon_overlay_should_trigger_metal3(gl_seen, state == METAL3_HOOKS_PRESENT)) {
        atomic_store_explicit(&g_metal3_checked, true, memory_order_release);
        os_unfair_lock_unlock(&g_metal3_lock);
        if (gl_seen) {
            gluon_overlay_log("metal3: OpenGL present active; skipping late Metal 3 trigger");
        }
        return;
    }

    Class nsapp = [NSApplication class];
    SEL hook_sel = sel_registerName("steammetalhook_init");
    if (nsapp == Nil || class_getInstanceMethod(nsapp, hook_sel) == NULL) {
        atomic_store_explicit(&g_metal3_checked, true, memory_order_release);
        os_unfair_lock_unlock(&g_metal3_lock);
        gluon_overlay_log("metal3: steammetalhook_init missing; late Metal hook skipped");
        return;
    }

    /* gameoverlayrenderer swizzles -[NSApplication init] with steammetalhook_init, so
     * -[NSApplication init]'s IMP is the overlay's setup function, which tail-calls
     * [self steammetalhook_init]. Calling that IMP on a lightweight trigger object runs
     * the one-time Metal 3 swizzle setup without re-initializing NSApplication. */
    Method m_init = class_getInstanceMethod(nsapp, @selector(init));
    if (m_init == NULL) {
        atomic_store_explicit(&g_metal3_checked, true, memory_order_release);
        os_unfair_lock_unlock(&g_metal3_lock);
        return;
    }

    IMP imp = method_getImplementation(m_init);
    GluonOverlayMetalHookTrigger *trigger = [[GluonOverlayMetalHookTrigger alloc] init];
    ((id (*)(id, SEL))imp)(trigger, hook_sel);
    atomic_store_explicit(&g_metal3_checked, true, memory_order_release);
    os_unfair_lock_unlock(&g_metal3_lock);

    gluon_overlay_log("metal3: triggered late overlay hooks (present=%d)",
                      metal3_overlay_hooks_present() == METAL3_HOOKS_PRESENT ? 1 : 0);
}

static void hooked_pre_present_drawable(id self, SEL _cmd, id drawable)
{
    gluon_overlay_ensure_metal3_hooks_if_needed();

    SEL present_sel = @selector(presentDrawable:);
    if (_cmd == present_sel) {
        IMP cur = class_getMethodImplementation(object_getClass(self), present_sel);
        if (cur != NULL && cur != (IMP)hooked_pre_present_drawable) {
            ((void (*)(id, SEL, id))cur)(self, _cmd, drawable);
            return;
        }
    }

    IMP orig = (IMP)atomic_load_explicit(&g_orig_pre_present_drawable, memory_order_acquire);
    if (orig != NULL) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, drawable);
    }
}

static void install_metal3_present_trigger(void)
{
    if (metal3_overlay_hooks_present() != METAL3_HOOKS_ABSENT) {
        return;
    }
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [dev newCommandQueue];
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    if (cb == nil) {
        return;
    }
    Class cb_cls = [cb class];
    SEL sel = @selector(presentDrawable:);
    Method m = class_getInstanceMethod(cb_cls, sel);
    if (m == NULL) {
        return;
    }
    IMP orig = method_getImplementation(m);
    if (orig != (IMP)hooked_pre_present_drawable) {
        atomic_store_explicit(&g_orig_pre_present_drawable, (uintptr_t)orig, memory_order_release);
        if (!class_addMethod(cb_cls, sel, (IMP)hooked_pre_present_drawable, method_getTypeEncoding(m))) {
            method_setImplementation(m, (IMP)hooked_pre_present_drawable);
        }
    }
}

__attribute__((visibility("default")))
void gluon_overlay_shim_install(void)
{
    if (atomic_exchange(&g_installed, true)) {
        return;
    }

    @autoreleasepool {
        gluon_overlay_apply_interposes();
        gluon_overlay_install_opengl_present();
        install_metal3_present_trigger();
        gluon_overlay_install_metal4_bridge();
        gluon_overlay_install_pipeline_variants();
        gluon_overlay_install_input_block();
        gluon_overlay_log("shim installed");
    }
}

__attribute__((visibility("default")))
void gluon_overlay_shim_set_active(int active)
{
    gluon_overlay_set_input_blocked(active);
}
