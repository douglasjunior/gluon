#import "overlay_policy.h"

#import <string.h>

bool gluon_overlay_format_supported(MTLPixelFormat format) {
    switch (format) {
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

GluonPipelineAction gluon_overlay_select_pipeline_variant(MTLPixelFormat pipeline_format,
                                                          MTLPixelFormat target_format) {
    if (pipeline_format == target_format) {
        return GLUON_PIPELINE_PASSTHROUGH;
    }
    if (!gluon_overlay_format_supported(target_format)) {
        return GLUON_PIPELINE_PASSTHROUGH;
    }
    return GLUON_PIPELINE_SUBSTITUTE;
}

const char *gluon_overlay_shader_for_format(MTLPixelFormat target_format, const char *orig_fragment_fn) {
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

bool gluon_overlay_should_block_event(bool overlay_active, NSEventType type) {
    if (!overlay_active) {
        return false;
    }
    /* Block downs, moves, drags, and scroll; let up events and FlagsChanged through so
     * keys/buttons held when opening the overlay are not left stuck. */
    switch (type) {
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
