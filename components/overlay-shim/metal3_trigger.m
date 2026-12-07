#import "metal3_trigger.h"
#import "metal3_trigger_state.h"
#import "objc_hook.h"
#import "opengl_present.h"
#import "overlay_log.h"

#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>

static os_unfair_lock g_metal3_lock = OS_UNFAIR_LOCK_INIT;
static GluonMetal3State g_metal3_state = GLUON_METAL3_IDLE;
static _Atomic(int) g_metal3_done_fast = 0;
static _Atomic(uintptr_t) g_orig_pre_present_drawable = 0;
static _Atomic(uintptr_t) g_exchanged_present_imp = 0;

@interface GluonOverlayMetalHookTrigger : NSObject
- (instancetype)steammetalhook_init;
@end

@implementation GluonOverlayMetalHookTrigger
- (instancetype)steammetalhook_init
{
    return self;
}
@end

static Class probe_command_buffer_class(void)
{
    static Class cached_cb_cls = Nil;
    static dispatch_once_t once_token;
    dispatch_once(&once_token, ^{
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> queue = [dev newCommandQueue];
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        cached_cb_cls = cb != nil ? [cb class] : Nil;
    });
    return cached_cb_cls;
}

static bool metal3_hooks_present_on_class(Class cb_cls)
{
    if (cb_cls == Nil) return false;
    return class_getInstanceMethod(cb_cls, sel_registerName("steamoverlay_presentDrawable:")) != NULL;
}

static void hooked_pre_present_drawable(id self, SEL _cmd, id drawable);

static bool run_trigger_and_capture(Class cb_cls, Class app_cls, IMP init_imp, SEL hook_sel)
{
    GluonOverlayMetalHookTrigger *trigger = [[GluonOverlayMetalHookTrigger alloc] init];
    ((id (*)(id, SEL))init_imp)(trigger, hook_sel);
    bool hooks_now_present = metal3_hooks_present_on_class(cb_cls);
    if (hooks_now_present) {
        Method m = class_getInstanceMethod(cb_cls, @selector(presentDrawable:));
        IMP cur = m != NULL ? method_getImplementation(m) : NULL;
        if (cur != NULL && cur != (IMP)hooked_pre_present_drawable) {
            atomic_store_explicit(&g_exchanged_present_imp, (uintptr_t)cur, memory_order_release);
        }
    }
    (void)app_cls;
    return hooks_now_present;
}

static void log_skipped_idle(GluonMetal3State after)
{
    if (after == GLUON_METAL3_SKIPPED_OPENGL) {
        gluon_overlay_log("metal3: OpenGL present active; skipping late Metal 3 trigger");
    } else if (after == GLUON_METAL3_SKIPPED_UNAVAILABLE) {
        gluon_overlay_log("metal3: Metal/hook unavailable; late Metal hook skipped");
    }
}

void gluon_overlay_ensure_metal3_hooks_if_needed(void)
{
    if (atomic_load_explicit(&g_metal3_done_fast, memory_order_acquire) != 0) {
        return;
    }

    Class cb_cls = probe_command_buffer_class();
    Class nsapp = [NSApplication class];
    SEL hook_sel = sel_registerName("steammetalhook_init");

    os_unfair_lock_lock(&g_metal3_lock);
    Method m_init = (nsapp != Nil) ? class_getInstanceMethod(nsapp, @selector(init)) : NULL;
    bool trigger_avail = (nsapp != Nil && m_init != NULL && class_getInstanceMethod(nsapp, hook_sel) != NULL);

    GluonMetal3State before = g_metal3_state;
    GluonMetal3Action action = gluon_metal3_state_begin(
        &g_metal3_state,
        cb_cls != Nil,
        gluon_overlay_opengl_present_seen(),
        metal3_hooks_present_on_class(cb_cls),
        trigger_avail);
    GluonMetal3State after = g_metal3_state;
    IMP init_imp = (action == GLUON_METAL3_ACTION_RUN_TRIGGER) ? method_getImplementation(m_init) : NULL;
    if (action == GLUON_METAL3_ACTION_NOOP && after != GLUON_METAL3_IN_PROGRESS) {
        atomic_store_explicit(&g_metal3_done_fast, 1, memory_order_release);
    }
    os_unfair_lock_unlock(&g_metal3_lock);

    if (action == GLUON_METAL3_ACTION_NOOP) {
        if (before == GLUON_METAL3_IDLE) log_skipped_idle(after);
        return;
    }

    /* Call foreign -[NSApplication init] IMP outside g_metal3_lock. */
    bool hooks_now_present = run_trigger_and_capture(cb_cls, nsapp, init_imp, hook_sel);

    os_unfair_lock_lock(&g_metal3_lock);
    gluon_metal3_state_finish(&g_metal3_state, hooks_now_present);
    atomic_store_explicit(&g_metal3_done_fast, 1, memory_order_release);
    os_unfair_lock_unlock(&g_metal3_lock);

    gluon_overlay_log("metal3: triggered late overlay hooks (present=%d)", hooks_now_present ? 1 : 0);
}

static void hooked_pre_present_drawable(id self, SEL _cmd, id drawable)
{
    gluon_overlay_ensure_metal3_hooks_if_needed();

    IMP exchanged = (IMP)atomic_load_explicit(&g_exchanged_present_imp, memory_order_acquire);
    if (gluon_metal3_resolve_dispatch(_cmd == @selector(presentDrawable:), exchanged != NULL) ==
        GLUON_METAL3_CALL_EXCHANGED) {
        ((void (*)(id, SEL, id))exchanged)(self, _cmd, drawable);
        return;
    }

    IMP orig = (IMP)atomic_load_explicit(&g_orig_pre_present_drawable, memory_order_acquire);
    if (orig != NULL) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, drawable);
    }
}

void gluon_overlay_install_metal3_trigger(void)
{
    Class cb_cls = probe_command_buffer_class();
    if (cb_cls == Nil || metal3_hooks_present_on_class(cb_cls)) {
        return;
    }
    gluon_objc_hook_atomic(cb_cls, @selector(presentDrawable:), (IMP)hooked_pre_present_drawable,
                           &g_orig_pre_present_drawable);
}

bool gluon_overlay_metal3_trigger_for_test(Class cb_cls, Class app_cls)
{
    SEL hook_sel = sel_registerName("steammetalhook_init");
    Method m_init = (app_cls != Nil) ? class_getInstanceMethod(app_cls, @selector(init)) : NULL;
    if (cb_cls == Nil || m_init == NULL || class_getInstanceMethod(app_cls, hook_sel) == NULL) {
        return false;
    }
    atomic_store_explicit(&g_exchanged_present_imp, 0, memory_order_release);
    atomic_store_explicit(&g_orig_pre_present_drawable, 0, memory_order_release);
    if (!gluon_objc_hook_atomic(cb_cls, @selector(presentDrawable:), (IMP)hooked_pre_present_drawable,
                                &g_orig_pre_present_drawable)) {
        return false;
    }
    bool ok = run_trigger_and_capture(cb_cls, app_cls, method_getImplementation(m_init), hook_sel);
    atomic_store_explicit(&g_metal3_done_fast, 1, memory_order_release);
    return ok;
}
