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
static Class g_cached_cb_cls = Nil;
static bool g_cb_cls_probed = false;

@interface GluonOverlayMetalHookTrigger : NSObject
- (instancetype)steammetalhook_init;
@end

@implementation GluonOverlayMetalHookTrigger
- (instancetype)steammetalhook_init
{
    return self;
}
@end

static Class probe_command_buffer_class_locked(void)
{
    if (!g_cb_cls_probed) {
        g_cb_cls_probed = true;
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> queue = [dev newCommandQueue];
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        g_cached_cb_cls = cb != nil ? [cb class] : Nil;
    }
    return g_cached_cb_cls;
}

static bool metal3_hooks_present_on_class(Class cb_cls)
{
    if (cb_cls == Nil) return false;
    return class_getInstanceMethod(cb_cls, sel_registerName("steamoverlay_presentDrawable:")) != NULL;
}

void gluon_overlay_ensure_metal3_hooks_if_needed(void)
{
    if (atomic_load_explicit(&g_metal3_done_fast, memory_order_acquire) != 0) {
        return;
    }

    os_unfair_lock_lock(&g_metal3_lock);
    Class cb_cls = probe_command_buffer_class_locked();
    Class nsapp = [NSApplication class];
    SEL hook_sel = sel_registerName("steammetalhook_init");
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
        if (before == GLUON_METAL3_IDLE) {
            if (after == GLUON_METAL3_SKIPPED_OPENGL) {
                gluon_overlay_log("metal3: OpenGL present active; skipping late Metal 3 trigger");
            } else if (after == GLUON_METAL3_SKIPPED_UNAVAILABLE) {
                gluon_overlay_log("metal3: Metal/hook unavailable; late Metal hook skipped");
            }
        }
        return;
    }

    /* Call foreign -[NSApplication init] IMP outside g_metal3_lock. */
    GluonOverlayMetalHookTrigger *trigger = [[GluonOverlayMetalHookTrigger alloc] init];
    ((id (*)(id, SEL))init_imp)(trigger, hook_sel);
    bool hooks_now_present = metal3_hooks_present_on_class(cb_cls);

    os_unfair_lock_lock(&g_metal3_lock);
    gluon_metal3_state_finish(&g_metal3_state, true);
    atomic_store_explicit(&g_metal3_done_fast, 1, memory_order_release);
    os_unfair_lock_unlock(&g_metal3_lock);

    gluon_overlay_log("metal3: triggered late overlay hooks (present=%d)", hooks_now_present ? 1 : 0);
}

static void hooked_pre_present_drawable(id self, SEL _cmd, id drawable)
{
    gluon_overlay_ensure_metal3_hooks_if_needed();

    /* steammetalhook_init uses method_exchangeImplementations(presentDrawable:, steamoverlay_presentDrawable:).
     * When entered via presentDrawable:, forward once to the newly exchanged IMP; when entered via the
     * exchanged selector (steamoverlay_presentDrawable:), call the original Metal IMP to avoid recursing. */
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

void gluon_overlay_install_metal3_trigger(void)
{
    os_unfair_lock_lock(&g_metal3_lock);
    Class cb_cls = probe_command_buffer_class_locked();
    os_unfair_lock_unlock(&g_metal3_lock);

    if (cb_cls == Nil || metal3_hooks_present_on_class(cb_cls)) {
        return;
    }
    gluon_objc_hook_atomic(cb_cls, @selector(presentDrawable:), (IMP)hooked_pre_present_drawable,
                           &g_orig_pre_present_drawable);
}
