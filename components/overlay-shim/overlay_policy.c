#include "overlay_policy.h"

#include <string.h>

bool gluon_overlay_format_supported(uint32_t pixel_format)
{
    switch (pixel_format) {
    case GLUON_PIXEL_FORMAT_RGBA8_UNORM:
    case GLUON_PIXEL_FORMAT_BGRA8_UNORM:
    case GLUON_PIXEL_FORMAT_BGRA8_UNORM_SRGB:
    case GLUON_PIXEL_FORMAT_RGB10A2_UNORM:
    case GLUON_PIXEL_FORMAT_BGR10A2_UNORM:
    case GLUON_PIXEL_FORMAT_RGBA16_FLOAT:
        return true;
    default:
        return false;
    }
}

bool gluon_overlay_is_overlay_shader(const char *fn_name)
{
    static const char prefix[] = "steamoverlay_";
    return fn_name != NULL && strncmp(fn_name, prefix, sizeof(prefix) - 1) == 0;
}

gluon_pipeline_action_t gluon_overlay_select_pipeline_variant(
    uint32_t pipeline_format,
    uint32_t target_format,
    bool is_overlay_pipeline)
{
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

const char *gluon_overlay_shader_for_format(uint32_t target_format, const char *orig_fragment_fn)
{
    if (orig_fragment_fn == NULL) {
        return NULL;
    }
    if (strcmp(orig_fragment_fn, "steamoverlay_update_ps") != 0) {
        return NULL;
    }
    if (target_format == GLUON_PIXEL_FORMAT_BGRA8_UNORM_SRGB ||
        target_format == GLUON_PIXEL_FORMAT_RGBA16_FLOAT) {
        return "steamoverlay_update_ps_hdr10";
    }
    return NULL;
}

bool gluon_overlay_should_block_event(int overlay_active, uint32_t event_type)
{
    if (overlay_active == 0) {
        return false;
    }
    /* NSEventType values from <AppKit/NSEvent.h>.
     * Block downs, moves, drags, and scroll; let up events and FlagsChanged through so
     * keys/buttons held when opening the overlay are not left stuck. */
    switch (event_type) {
    case 1:  /* LeftMouseDown */
    case 3:  /* RightMouseDown */
    case 5:  /* MouseMoved */
    case 6:  /* LeftMouseDragged */
    case 7:  /* RightMouseDragged */
    case 10: /* KeyDown */
    case 22: /* ScrollWheel */
    case 25: /* OtherMouseDown */
    case 27: /* OtherMouseDragged */
        return true;
    default:
        return false;
    }
}

bool gluon_pipeline_tracking_is_active(gluon_pipeline_tracking_state_t state)
{
    return state == GLUON_PIPELINE_TRACKING_ACTIVE;
}

bool gluon_pipeline_tracking_on_overlay_pso(gluon_pipeline_tracking_state_t *state)
{
    if (state == NULL || *state == GLUON_PIPELINE_TRACKING_ACTIVE) {
        return false;
    }
    *state = GLUON_PIPELINE_TRACKING_ACTIVE;
    return true;
}

bool gluon_overlay_should_trigger_metal3(bool opengl_present_seen, bool metal3_hooks_already_present)
{
    return !opengl_present_seen && !metal3_hooks_already_present;
}
