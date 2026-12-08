/* Late start of the Steam overlay's Metal 3 hooks.
 *
 * gameoverlayrenderer.dylib installs its Metal hooks from its own -[NSApplication steammetalhook_init], which it swaps
 * with -[NSApplication init] so that they run when the app starts. Under Wine the overlay is loaded after
 * NSApplication was initialized, so that never happens and the overlay draws nothing on Metal titles. Gluon hooks
 * -[MTLCommandBuffer presentDrawable:] on the concrete command buffer class, and on the first present of a title that
 * does not draw through OpenGL it runs the overlay's installer, now the IMP of -[NSApplication init], on a dummy
 * object (GluonOverlayMetalHookTrigger) instead of the real application.
 *
 * The installer then hooks presentDrawable: itself, around Gluon's hook: either it swaps presentDrawable: with its
 * steamoverlay_presentDrawable: and calls that, which is now Gluon's hook, or it replaces presentDrawable: and calls
 * the IMP it replaced, again Gluon's hook. Either way every later present runs Steam's hook, which calls Gluon's hook,
 * which calls the original. Only the present that ran the installer is already inside Gluon's hook, so that one is
 * forwarded to Steam's new IMP. */
#import "metal3_trigger.h"
#import "objc_hook.h"
#import "opengl_present.h"
#import "overlay_log.h"

#import <Foundation/Foundation.h>
#import <stdatomic.h>

static Class g_cb_cls;
static Class g_app_cls;
static atomic_bool g_started_or_skipped;
static _Atomic(uintptr_t) g_orig_present_drawable;
static _Atomic(uintptr_t) g_steam_present_drawable;

@interface GluonOverlayMetalHookTrigger : NSObject
@end

@implementation GluonOverlayMetalHookTrigger
/* The installer ends by calling [self steammetalhook_init] to run the init it swapped out, NSApplication's real one.
 * The dummy answers with itself, so the installer runs and nothing is initialized. */
- (instancetype)steammetalhook_init {
    return self;
}
@end

static SEL steam_installer_selector(void) {
    return sel_registerName("steammetalhook_init");
}

static bool steam_hooks_present(void) {
    return class_getInstanceMethod(g_cb_cls, sel_registerName("steamoverlay_presentDrawable:")) != NULL;
}

const char *gluon_metal3_skip_reason(bool metal_available, bool steam_hooks_present, bool opengl_present_seen,
                                     bool steam_installer_present) {
    if (!metal_available) return "no Metal command buffer class";
    if (steam_hooks_present) return "the overlay's Metal hooks are already installed";
    if (opengl_present_seen) return "the title presents through OpenGL";
    if (!steam_installer_present) return "the overlay's installer is not on NSApplication";
    return NULL;
}

/* Runs the overlay's installer on a dummy and returns Steam's new presentDrawable: IMP, or NULL if it did not hook. */
static IMP run_steam_installer(IMP gluon_hook) {
    IMP installer = method_getImplementation(class_getInstanceMethod(g_app_cls, @selector(init)));
    GluonOverlayMetalHookTrigger *dummy = [[GluonOverlayMetalHookTrigger alloc] init];
    /* The installer was written as the method steammetalhook_init, so it gets that as _cmd. */
    ((id (*)(id, SEL))installer)(dummy, steam_installer_selector());
    IMP present = method_getImplementation(class_getInstanceMethod(g_cb_cls, @selector(presentDrawable:)));
    return present != gluon_hook ? present : NULL;
}

static void hooked_present_drawable(id self, SEL _cmd, id drawable);

bool gluon_metal3_start_steam_hooks_once(void) {
    if (g_cb_cls == Nil || atomic_exchange(&g_started_or_skipped, true)) return false;
    const char *skip = gluon_metal3_skip_reason(true, steam_hooks_present(), gluon_overlay_opengl_present_seen(),
                                                class_getInstanceMethod(g_app_cls, steam_installer_selector()) != NULL);
    if (skip) {
        gluon_overlay_log("metal3: not starting the overlay's Metal hooks: %s", skip);
        return false;
    }
    IMP steam = run_steam_installer((IMP)hooked_present_drawable);
    atomic_store_explicit(&g_steam_present_drawable, (uintptr_t)steam, memory_order_release);
    gluon_overlay_log("metal3: %s",
                      steam ? "started the overlay's Metal hooks" : "the overlay's installer hooked nothing");
    return steam != NULL;
}

static void hooked_present_drawable(id self, SEL _cmd, id drawable) {
    IMP next = (IMP)atomic_load_explicit(&g_orig_present_drawable, memory_order_acquire);
    if (gluon_metal3_start_steam_hooks_once()) {
        next = (IMP)atomic_load_explicit(&g_steam_present_drawable, memory_order_acquire);
    }
    ((void (*)(id, SEL, id))next)(self, _cmd, drawable);
}

void gluon_metal3_install_trigger(Class cb_cls, Class app_cls) {
    if (cb_cls == Nil) {
        gluon_overlay_log("metal3: %s", gluon_metal3_skip_reason(false, false, false, false));
        return;
    }
    g_cb_cls = cb_cls;
    g_app_cls = app_cls;
    if (steam_hooks_present()) return;
    gluon_objc_hook_method(cb_cls, @selector(presentDrawable:), (IMP)hooked_present_drawable, &g_orig_present_drawable);
}
