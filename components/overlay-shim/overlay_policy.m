#import "overlay_policy.h"

#import <AppKit/NSEvent.h>
#import <Metal/MTLPixelFormat.h>
#import <string.h>

bool gluon_overlay_format_supported(uint32_t pixel_format) {
    switch (pixel_format) {
    case MTLPixelFormatRGBA8Unorm:
    case MTLPixelFormatBGRA8Unorm:
    case MTLPixelFormatBGRA8Unorm_sRGB:
    case MTLPixelFormatRGB10A2Unorm:
    case MTLPixelFormatBGR10A2Unorm:
    case MTLPixelFormatRGBA16Float:
        return true;
    default:
        return false;
    }
}

bool gluon_overlay_is_overlay_shader(const char *fn_name) {
    static const char prefix[] = "steamoverlay_";
    return fn_name != NULL && strncmp(fn_name, prefix, sizeof(prefix) - 1) == 0;
}

gluon_pipeline_action_t gluon_overlay_select_pipeline_variant(uint32_t pipeline_format, uint32_t target_format,
                                                              bool is_overlay_pipeline) {
    if (!is_overlay_pipeline) {
        return GLUON_PIPELINE_PASSTHROUGH;
    }
    if (pipeline_format == target_format) {
        return GLUON_PIPELINE_PASSTHROUGH;
    }
    if (!gluon_overlay_format_supported(target_format)) {
        return GLUON_PIPELINE_PASSTHROUGH;
    }
    return GLUON_PIPELINE_SUBSTITUTE;
}

const char *gluon_overlay_shader_for_format(uint32_t target_format, const char *orig_fragment_fn) {
    if (orig_fragment_fn == NULL) {
        return NULL;
    }
    if (strcmp(orig_fragment_fn, "steamoverlay_update_ps") != 0) {
        return NULL;
    }
    if (target_format == MTLPixelFormatBGRA8Unorm_sRGB || target_format == MTLPixelFormatRGBA16Float) {
        return "steamoverlay_update_ps_hdr10";
    }
    return NULL;
}

bool gluon_overlay_should_block_event(int overlay_active, uint32_t event_type) {
    if (overlay_active == 0) {
        return false;
    }
    /* Block downs, moves, drags, and scroll; let up events and FlagsChanged through so
     * keys/buttons held when opening the overlay are not left stuck. */
    switch (event_type) {
    case NSEventTypeLeftMouseDown:
    case NSEventTypeRightMouseDown:
    case NSEventTypeMouseMoved:
    case NSEventTypeLeftMouseDragged:
    case NSEventTypeRightMouseDragged:
    case NSEventTypeKeyDown:
    case NSEventTypeScrollWheel:
    case NSEventTypeOtherMouseDown:
    case NSEventTypeOtherMouseDragged:
        return true;
    default:
        return false;
    }
}
