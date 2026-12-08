#import "input_block.h"
#import "objc_hook.h"
#import "overlay_log.h"
#import "overlay_policy.h"

#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>

static atomic_int g_overlay_active = 0;
static os_unfair_lock g_input_lock = OS_UNFAIR_LOCK_INIT;
static _Atomic(uintptr_t) g_orig_nsapp_send_event = 0;
static _Atomic(uintptr_t) g_orig_wine_send_event = 0;
static atomic_bool g_wine_hooked = false;
static atomic_bool g_nsapp_hooked = false;

static void hooked_nsapp_send_event(id self, SEL _cmd, NSEvent *event) {
    int active = atomic_load_explicit(&g_overlay_active, memory_order_acquire);
    if (event != nil && gluon_overlay_should_block_event(active, (uint32_t)[event type])) return;
    IMP orig = (IMP)atomic_load_explicit(&g_orig_nsapp_send_event, memory_order_acquire);
    if (orig != NULL) ((void (*)(id, SEL, NSEvent *))orig)(self, _cmd, event);
}

static void hooked_wine_send_event(id self, SEL _cmd, NSEvent *event) {
    int active = atomic_load_explicit(&g_overlay_active, memory_order_acquire);
    if (event != nil && gluon_overlay_should_block_event(active, (uint32_t)[event type])) return;
    IMP orig = (IMP)atomic_load_explicit(&g_orig_wine_send_event, memory_order_acquire);
    if (orig != NULL) ((void (*)(id, SEL, NSEvent *))orig)(self, _cmd, event);
}

static void try_hook_wine_application(void) {
    if (atomic_load_explicit(&g_wine_hooked, memory_order_acquire)) return;
    os_unfair_lock_lock(&g_input_lock);
    if (!atomic_load_explicit(&g_wine_hooked, memory_order_relaxed)) {
        Class wine_cls = objc_getClass("WineApplication");
        if (wine_cls != Nil && gluon_objc_hook_method(wine_cls, @selector(sendEvent:), (IMP)hooked_wine_send_event,
                                                      &g_orig_wine_send_event)) {
            atomic_store_explicit(&g_wine_hooked, true, memory_order_release);
            gluon_overlay_log("input: hooked -[WineApplication sendEvent:]");
        }
    }
    os_unfair_lock_unlock(&g_input_lock);
}

void gluon_overlay_input_on_image(void) {
    if (!atomic_load_explicit(&g_wine_hooked, memory_order_acquire)) {
        try_hook_wine_application();
    }
}

void gluon_overlay_install_input_block(void) {
    os_unfair_lock_lock(&g_input_lock);
    if (!atomic_load_explicit(&g_nsapp_hooked, memory_order_relaxed) &&
        gluon_objc_hook_method([NSApplication class], @selector(sendEvent:), (IMP)hooked_nsapp_send_event,
                               &g_orig_nsapp_send_event)) {
        atomic_store_explicit(&g_nsapp_hooked, true, memory_order_release);
    }
    os_unfair_lock_unlock(&g_input_lock);

    try_hook_wine_application();
    if (!atomic_load_explicit(&g_nsapp_hooked, memory_order_acquire) &&
        !atomic_load_explicit(&g_wine_hooked, memory_order_acquire)) {
        gluon_overlay_log("input: sendEvent: unavailable; input blocking disabled");
    }
}

void gluon_overlay_set_input_blocked(int active) {
    int normalized = active ? 1 : 0;
    if (normalized != 0 && !atomic_load_explicit(&g_wine_hooked, memory_order_acquire)) {
        try_hook_wine_application();
    }
    int prev = atomic_exchange_explicit(&g_overlay_active, normalized, memory_order_acq_rel);
    if (prev != normalized) {
        gluon_overlay_log("active=%d (input %s)", normalized, normalized ? "blocked" : "released");
    }
}
