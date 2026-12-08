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
        /* The interposes come first because the OpenGL hook calls the overlay's CGLFlushDrawable they resolve; the
         * add-image callback comes last, once every table it reads is ready. The Metal hooks find their concrete
         * classes from one device, command queue and command buffer (all nil without Metal). */
        gluon_overlay_collect_interposes();
        gluon_overlay_install_opengl_present();
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        id<MTLCommandBuffer> command_buffer = [[device newCommandQueue] commandBuffer];
        gluon_metal3_install_trigger([command_buffer class], [NSApplication class]);
        gluon_overlay_install_metal4_bridge(device);
        gluon_overlay_install_pipeline_variants(device, [command_buffer class]);
        gluon_overlay_install_input_block();
        _dyld_register_func_for_add_image(on_dyld_image_added);
        gluon_overlay_log("shim installed");
    }
}

__attribute__((visibility("default"))) void gluon_overlay_shim_set_active(int active) {
    gluon_overlay_set_input_blocked(active);
}
