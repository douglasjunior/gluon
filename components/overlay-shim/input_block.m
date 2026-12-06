#import "input_block.h"
#import "overlay_log.h"
#import "overlay_policy.h"

#import <AppKit/AppKit.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>

static atomic_int g_overlay_active = 0;
static os_unfair_lock g_input_lock = OS_UNFAIR_LOCK_INIT;
static IMP g_orig_nsapp_send_event = NULL;
static IMP g_orig_wine_send_event = NULL;
static bool g_wine_hooked = false;
static bool g_nsapp_hooked = false;
static atomic_bool g_dyld_registered = false;

static void hooked_nsapp_send_event(id self, SEL _cmd, NSEvent *event)
{
    int active = atomic_load_explicit(&g_overlay_active, memory_order_acquire);
    if (event != nil && gluon_overlay_should_block_event(active, (uint32_t)[event type])) {
        return;
    }
    if (g_orig_nsapp_send_event != NULL) {
        ((void (*)(id, SEL, NSEvent *))g_orig_nsapp_send_event)(self, _cmd, event);
    }
}

static void hooked_wine_send_event(id self, SEL _cmd, NSEvent *event)
{
    int active = atomic_load_explicit(&g_overlay_active, memory_order_acquire);
    if (event != nil && gluon_overlay_should_block_event(active, (uint32_t)[event type])) {
        return;
    }
    if (g_orig_wine_send_event != NULL) {
        ((void (*)(id, SEL, NSEvent *))g_orig_wine_send_event)(self, _cmd, event);
    }
}

static void try_hook_wine_application(void)
{
    os_unfair_lock_lock(&g_input_lock);
    if (!g_wine_hooked) {
        Class wine_cls = objc_getClass("WineApplication");
        if (wine_cls != Nil) {
            Method m = class_getInstanceMethod(wine_cls, @selector(sendEvent:));
            if (m != NULL && method_getImplementation(m) != (IMP)hooked_wine_send_event) {
                g_orig_wine_send_event = method_setImplementation(m, (IMP)hooked_wine_send_event);
                g_wine_hooked = true;
                gluon_overlay_log("input: hooked -[WineApplication sendEvent:]");
            }
        }
    }
    os_unfair_lock_unlock(&g_input_lock);
}

static void on_image_added(const struct mach_header *mh, intptr_t slide)
{
    (void)mh;
    (void)slide;
    if (!g_wine_hooked) {
        try_hook_wine_application();
    }
}

void gluon_overlay_install_input_block(void)
{
    os_unfair_lock_lock(&g_input_lock);
    if (!g_nsapp_hooked) {
        Class nsapp_cls = [NSApplication class];
        Method m = nsapp_cls != Nil ? class_getInstanceMethod(nsapp_cls, @selector(sendEvent:)) : NULL;
        if (m != NULL) {
            g_orig_nsapp_send_event = method_setImplementation(m, (IMP)hooked_nsapp_send_event);
            g_nsapp_hooked = true;
        }
    }
    os_unfair_lock_unlock(&g_input_lock);

    /* Register outside g_input_lock: _dyld_register_func_for_add_image invokes on_image_added
     * synchronously for already-loaded images, which acquires g_input_lock. */
    if (!atomic_exchange(&g_dyld_registered, true)) {
        _dyld_register_func_for_add_image(on_image_added);
    }

    try_hook_wine_application();
    if (!g_nsapp_hooked && !g_wine_hooked) {
        gluon_overlay_log("input: sendEvent: unavailable; input blocking disabled");
    }
}

void gluon_overlay_set_input_blocked(int active)
{
    int normalized = active ? 1 : 0;
    if (normalized != 0 && !g_wine_hooked) {
        try_hook_wine_application();
    }
    int prev = atomic_exchange_explicit(&g_overlay_active, normalized, memory_order_acq_rel);
    if (prev != normalized) {
        gluon_overlay_log("active=%d (input %s)", normalized, normalized ? "blocked" : "released");
    }
}
