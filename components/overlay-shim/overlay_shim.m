#import "input_block.h"
#import "interpose.h"
#import "metal4_bridge.h"
#import "opengl_present.h"
#import "overlay_log.h"
#import "pipeline_variants.h"

#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static atomic_bool g_installed = false;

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

static void ensure_late_metal3_overlay_hooks(void)
{
    metal3_hook_state_t state = metal3_overlay_hooks_present();
    if (state == METAL3_HOOKS_PRESENT) {
        return;
    }
    if (state == METAL3_UNAVAILABLE) {
        gluon_overlay_log("metal3: Metal unavailable; late Metal hook skipped");
        return;
    }
    Class nsapp = [NSApplication class];
    SEL hook_sel = sel_registerName("steammetalhook_init");
    if (nsapp == Nil || class_getInstanceMethod(nsapp, hook_sel) == NULL) {
        gluon_overlay_log("metal3: steammetalhook_init missing; late Metal hook skipped");
        return;
    }
    /* gameoverlayrenderer swizzles -[NSApplication init] with steammetalhook_init, so
     * -[NSApplication init]'s IMP is the overlay's setup function, which tail-calls
     * [self steammetalhook_init]. Calling that IMP on a lightweight trigger object runs
     * the one-time Metal 3 swizzle setup without re-initializing NSApplication. */
    Method m_init = class_getInstanceMethod(nsapp, @selector(init));
    if (m_init == NULL) {
        return;
    }
    IMP imp = method_getImplementation(m_init);
    GluonOverlayMetalHookTrigger *trigger = [[GluonOverlayMetalHookTrigger alloc] init];
    ((id (*)(id, SEL))imp)(trigger, hook_sel);
    gluon_overlay_log("metal3: triggered late overlay hooks (present=%d)",
                      metal3_overlay_hooks_present() == METAL3_HOOKS_PRESENT ? 1 : 0);
}

__attribute__((visibility("default")))
void gluon_overlay_shim_install(void)
{
    if (atomic_exchange(&g_installed, true)) {
        return;
    }

    @autoreleasepool {
        ensure_late_metal3_overlay_hooks();
        gluon_overlay_apply_interposes();
        gluon_overlay_install_metal4_bridge();
        gluon_overlay_install_pipeline_variants();
        gluon_overlay_install_opengl_present();
        gluon_overlay_install_input_block();
        gluon_overlay_log("shim installed");
    }
}

__attribute__((visibility("default")))
void gluon_overlay_shim_set_active(int active)
{
    gluon_overlay_set_input_blocked(active);
}
