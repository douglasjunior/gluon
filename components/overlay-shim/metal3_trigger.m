/* Late start of the Steam overlay's Metal 3 hooks.
 *
 * gameoverlayrenderer.dylib installs its Metal hooks from -[NSApplication steammetalhook_init], which it swaps with
 * -[NSApplication init]. Under Wine the overlay is loaded after NSApplication was initialized, so that code never
 * runs and the overlay draws nothing on Metal titles. Gluon hooks -[MTLCommandBuffer presentDrawable:] on the
 * concrete command buffer class; on the first present of a title that does not draw through OpenGL it calls the
 * overlay's init (now at -[NSApplication init]) on a dummy object, and the overlay hooks presentDrawable: itself.
 *
 * The overlay may install its hook in two ways, and Gluon's hook, being the IMP it found, ends up inside it:
 * - EXCHANGED: presentDrawable: and steamoverlay_presentDrawable: swap IMPs. Steam's code then calls Gluon's hook
 *   through steamoverlay_presentDrawable:, which must call the original.
 * - REPLACED: presentDrawable: gets Steam's IMP, which calls the IMP it replaced (Gluon's hook) as the original.
 * In both cases the present that ran the trigger is already inside Gluon's hook and is forwarded to Steam's IMP once,
 * so the first frame is drawn through the overlay too. The decisions are in metal3_trigger_state.c. */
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
static _Atomic(int) g_metal3_settled = 0;
static _Atomic(uintptr_t) g_orig_present_drawable = 0;
static _Atomic(uintptr_t) g_steam_present_imp = 0;
static _Atomic(int) g_hook_mode = GLUON_METAL3_HOOK_NONE;

@interface GluonOverlayMetalHookTrigger : NSObject
- (instancetype)steammetalhook_init;
@end

@implementation GluonOverlayMetalHookTrigger
- (instancetype)steammetalhook_init {
    return self;
}
@end

static Class command_buffer_class(void) {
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

static bool steam_metal_hooks_installed(Class cb_cls) {
    if (cb_cls == Nil) return false;
    return class_getInstanceMethod(cb_cls, sel_registerName("steamoverlay_presentDrawable:")) != NULL;
}

static void hooked_present_drawable(id self, SEL _cmd, id drawable);

bool gluon_metal3_run_steam_hook_init(Class cb_cls, IMP init_imp, SEL hook_sel, IMP hook_imp, IMP *out_steam_imp,
                                      GluonMetal3HookMode *out_mode) {
    if (out_steam_imp) *out_steam_imp = NULL;
    if (out_mode) *out_mode = GLUON_METAL3_HOOK_NONE;
    if (cb_cls == Nil || init_imp == NULL || hook_sel == NULL) return false;

    GluonOverlayMetalHookTrigger *trigger = [[GluonOverlayMetalHookTrigger alloc] init];
    ((id (*)(id, SEL))init_imp)(trigger, hook_sel);

    Method m_present = class_getInstanceMethod(cb_cls, @selector(presentDrawable:));
    IMP cur = m_present != NULL ? method_getImplementation(m_present) : NULL;
    Method m_overlay = class_getInstanceMethod(cb_cls, sel_registerName("steamoverlay_presentDrawable:"));
    IMP ov_imp = m_overlay != NULL ? method_getImplementation(m_overlay) : NULL;

    bool changed = (cur != NULL && cur != hook_imp);
    GluonMetal3HookMode mode = gluon_metal3_classify_hook(changed, ov_imp == hook_imp);
    if (out_mode) *out_mode = mode;
    if (changed && out_steam_imp) *out_steam_imp = cur;
    return mode != GLUON_METAL3_HOOK_NONE || m_overlay != NULL;
}

static void log_skipped_idle(GluonMetal3State after) {
    if (after == GLUON_METAL3_SKIPPED_OPENGL) {
        gluon_overlay_log("metal3: OpenGL present active; skipping late Metal 3 trigger");
    } else if (after == GLUON_METAL3_SKIPPED_UNAVAILABLE) {
        gluon_overlay_log("metal3: Metal/hook unavailable; late Metal hook skipped");
    }
}

/* Runs the overlay's hook installer the first time it is needed and possible. Returns true only for the call that ran
 * it. */
static bool run_steam_hook_init_once(void) {
    if (atomic_load_explicit(&g_metal3_settled, memory_order_acquire) != 0) {
        return false;
    }

    Class cb_cls = command_buffer_class();
    Class nsapp = [NSApplication class];
    SEL hook_sel = sel_registerName("steammetalhook_init");

    os_unfair_lock_lock(&g_metal3_lock);
    Method m_init = (nsapp != Nil) ? class_getInstanceMethod(nsapp, @selector(init)) : NULL;
    bool trigger_avail = (nsapp != Nil && m_init != NULL && class_getInstanceMethod(nsapp, hook_sel) != NULL);

    GluonMetal3State before = g_metal3_state;
    GluonMetal3Action action =
        gluon_metal3_state_begin(&g_metal3_state, cb_cls != Nil, gluon_overlay_opengl_present_seen(),
                                 steam_metal_hooks_installed(cb_cls), trigger_avail);
    GluonMetal3State after = g_metal3_state;
    IMP init_imp = (action == GLUON_METAL3_ACTION_RUN_TRIGGER) ? method_getImplementation(m_init) : NULL;
    if (action == GLUON_METAL3_ACTION_NOOP && after != GLUON_METAL3_IN_PROGRESS) {
        atomic_store_explicit(&g_metal3_settled, 1, memory_order_release);
    }
    os_unfair_lock_unlock(&g_metal3_lock);

    if (action == GLUON_METAL3_ACTION_NOOP) {
        if (before == GLUON_METAL3_IDLE) log_skipped_idle(after);
        return false;
    }

    /* Call foreign -[NSApplication init] IMP outside g_metal3_lock. */
    IMP steam_imp = NULL;
    GluonMetal3HookMode mode = GLUON_METAL3_HOOK_NONE;
    bool hooks_now_present =
        gluon_metal3_run_steam_hook_init(cb_cls, init_imp, hook_sel, (IMP)hooked_present_drawable, &steam_imp, &mode);
    if (steam_imp != NULL) {
        atomic_store_explicit(&g_steam_present_imp, (uintptr_t)steam_imp, memory_order_release);
    }
    atomic_store_explicit(&g_hook_mode, (int)mode, memory_order_release);

    os_unfair_lock_lock(&g_metal3_lock);
    gluon_metal3_state_finish(&g_metal3_state, hooks_now_present);
    atomic_store_explicit(&g_metal3_settled, 1, memory_order_release);
    os_unfair_lock_unlock(&g_metal3_lock);

    gluon_overlay_log("metal3: triggered late overlay hooks (present=%d, mode=%d)", hooks_now_present ? 1 : 0,
                      (int)mode);
    return true;
}

void gluon_overlay_ensure_metal3_hooks_if_needed(void) {
    (void)run_steam_hook_init_once();
}

static void hooked_present_drawable(id self, SEL _cmd, id drawable) {
    bool just_triggered = run_steam_hook_init_once();

    IMP steam_imp = (IMP)atomic_load_explicit(&g_steam_present_imp, memory_order_acquire);
    GluonMetal3HookMode mode = (GluonMetal3HookMode)atomic_load_explicit(&g_hook_mode, memory_order_acquire);
    if (steam_imp != NULL && gluon_metal3_resolve_dispatch(mode, just_triggered, _cmd == @selector(presentDrawable:)) ==
                                 GLUON_METAL3_FORWARD_TO_STEAM) {
        ((void (*)(id, SEL, id))steam_imp)(self, _cmd, drawable);
        return;
    }

    IMP orig = (IMP)atomic_load_explicit(&g_orig_present_drawable, memory_order_acquire);
    if (orig != NULL) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, drawable);
    }
}

void gluon_overlay_install_metal3_trigger(void) {
    Class cb_cls = command_buffer_class();
    if (cb_cls == Nil || steam_metal_hooks_installed(cb_cls)) {
        return;
    }
    gluon_objc_hook_method(cb_cls, @selector(presentDrawable:), (IMP)hooked_present_drawable, &g_orig_present_drawable);
}
