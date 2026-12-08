#import "input_block.h"
#import "objc_hook.h"
#import "overlay_log.h"
#import "overlay_policy.h"

#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static atomic_int g_overlay_active = 0;
static _Atomic(uintptr_t) g_orig_nsapp_send_event = 0;
static _Atomic(uintptr_t) g_orig_wine_send_event = 0;
static atomic_bool g_wine_hooked = false;

static void forward_unless_blocked(id self, SEL _cmd, NSEvent *event, _Atomic(uintptr_t) *orig_slot) {
    int active = atomic_load_explicit(&g_overlay_active, memory_order_acquire);
    if (gluon_overlay_should_block_event(active, [event type])) return;
    IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
    ((void (*)(id, SEL, NSEvent *))orig)(self, _cmd, event);
}

static void hooked_nsapp_send_event(id self, SEL _cmd, NSEvent *event) {
    forward_unless_blocked(self, _cmd, event, &g_orig_nsapp_send_event);
}

static void hooked_wine_send_event(id self, SEL _cmd, NSEvent *event) {
    forward_unless_blocked(self, _cmd, event, &g_orig_wine_send_event);
}

/* WineApplication, which overrides sendEvent:, exists only once winemac.drv is loaded, which can be after the shim,
 * so this is retried on every image load until it succeeds. Hooking twice at once is harmless: both calls install
 * the same hook over the same original. */
static void try_hook_wine_application(void) {
    if (atomic_load_explicit(&g_wine_hooked, memory_order_acquire)) return;
    Class wine_cls = objc_getClass("WineApplication");
    if (wine_cls == Nil) return;
    if (gluon_objc_hook_method(wine_cls, @selector(sendEvent:), (IMP)hooked_wine_send_event, &g_orig_wine_send_event) &&
        !atomic_exchange_explicit(&g_wine_hooked, true, memory_order_acq_rel)) {
        gluon_overlay_log("input: hooked -[WineApplication sendEvent:]");
    }
}

void gluon_overlay_input_on_image(void) {
    try_hook_wine_application();
}

void gluon_overlay_install_input_block(void) {
    if (!gluon_objc_hook_method([NSApplication class], @selector(sendEvent:), (IMP)hooked_nsapp_send_event,
                                &g_orig_nsapp_send_event)) {
        gluon_overlay_log("input: -[NSApplication sendEvent:] unavailable; input blocking disabled");
    }
    try_hook_wine_application();
}

void gluon_overlay_set_input_blocked(int active) {
    int normalized = active ? 1 : 0;
    if (normalized != 0) try_hook_wine_application();
    int prev = atomic_exchange_explicit(&g_overlay_active, normalized, memory_order_acq_rel);
    if (prev != normalized) {
        gluon_overlay_log("active=%d (input %s)", normalized, normalized ? "blocked" : "released");
    }
}
