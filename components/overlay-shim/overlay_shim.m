#import "input_block.h"
#import "interpose.h"
#import "metal3_trigger.h"
#import "metal4_bridge.h"
#import "opengl_present.h"
#import "overlay_log.h"
#import "pipeline_variants.h"

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>

/* The concrete class of a Metal command buffer on this device, or Nil without Metal. */
static Class metal_command_buffer_class(void) {
    id<MTLCommandBuffer> cb = [[MTLCreateSystemDefaultDevice() newCommandQueue] commandBuffer];
    return cb != nil ? [cb class] : Nil;
}

static atomic_bool g_installed = false;

static void on_dyld_image_added(const struct mach_header *mh, intptr_t slide) {
    gluon_overlay_interpose_on_image(mh, slide);
    gluon_overlay_input_on_image();
}

__attribute__((visibility("default"))) void gluon_overlay_shim_install(void) {
    if (atomic_exchange(&g_installed, true)) {
        return;
    }

    @autoreleasepool {
        /* Install order:
         * 1. Rebind gameoverlayrenderer __interpose entries (populates CGLFlushDrawable pointer).
         * 2. Hook -[NSOpenGLContext flushBuffer] using the resolved CGLFlushDrawable pointer.
         * 3. Hook presentDrawable: to start the overlay's Metal hooks late (skipped for OpenGL titles).
         * 4. Install the Metal 4 -> Metal 3 signalDrawable: bridge (starts the overlay's Metal hooks on demand).
         * 5. Install Metal pipeline format variant substitution hooks.
         * 6. Hook NSApplication/WineApplication sendEvent: for overlay input blocking.
         * 7. Register the single dyld add-image callback after all hook tables are ready. */
        gluon_overlay_apply_interposes();
        gluon_overlay_install_opengl_present();
        gluon_metal3_install_trigger(metal_command_buffer_class(), [NSApplication class]);
        gluon_overlay_install_metal4_bridge();
        gluon_overlay_install_pipeline_variants();
        gluon_overlay_install_input_block();
        _dyld_register_func_for_add_image(on_dyld_image_added);
        gluon_overlay_log("shim installed");
    }
}

__attribute__((visibility("default"))) void gluon_overlay_shim_set_active(int active) {
    gluon_overlay_set_input_blocked(active);
}
