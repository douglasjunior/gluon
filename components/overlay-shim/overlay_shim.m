#import "input_block.h"
#import "interpose.h"
#import "metal3_trigger.h"
#import "metal4_bridge.h"
#import "opengl_present.h"
#import "overlay_log.h"
#import "pipeline_variants.h"

#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>

static atomic_bool g_installed = false;
static atomic_bool g_dyld_registered = false;

static void on_dyld_image_added(const struct mach_header *mh, intptr_t slide)
{
    gluon_overlay_interpose_on_image(mh, slide);
    gluon_overlay_input_on_image();
}

__attribute__((visibility("default")))
void gluon_overlay_shim_install(void)
{
    if (atomic_exchange(&g_installed, true)) {
        return;
    }

    @autoreleasepool {
        /* Install order:
         * 1. Rebind gameoverlayrenderer __interpose entries (populates CGLFlushDrawable pointer).
         * 2. Hook -[NSOpenGLContext flushBuffer] using the resolved CGLFlushDrawable pointer.
         * 3. Install Metal 3 late-hook trigger on presentDrawable: (observes OpenGL present flag).
         * 4. Install Metal 4 -> Metal 3 signalDrawable: bridge (calls Metal 3 trigger on demand).
         * 5. Install Metal pipeline format variant substitution hooks.
         * 6. Hook NSApplication/WineApplication sendEvent: for overlay input blocking.
         * 7. Register the single dyld add-image callback after all hook tables are ready. */
        gluon_overlay_apply_interposes();
        gluon_overlay_install_opengl_present();
        gluon_overlay_install_metal3_trigger();
        gluon_overlay_install_metal4_bridge();
        gluon_overlay_install_pipeline_variants();
        gluon_overlay_install_input_block();
        if (!atomic_exchange(&g_dyld_registered, true)) {
            _dyld_register_func_for_add_image(on_dyld_image_added);
        }
        gluon_overlay_log("shim installed");
    }
}

__attribute__((visibility("default")))
void gluon_overlay_shim_set_active(int active)
{
    gluon_overlay_set_input_blocked(active);
}
