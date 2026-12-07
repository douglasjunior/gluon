#ifndef GLUON_OVERLAY_POLICY_H
#define GLUON_OVERLAY_POLICY_H

#include <stdbool.h>
#include <stdint.h>

/* MTLPixelFormat values from <Metal/MTLPixelFormat.h>. */
enum {
    GLUON_PIXEL_FORMAT_RGBA8_UNORM = 70,
    GLUON_PIXEL_FORMAT_BGRA8_UNORM = 80,
    GLUON_PIXEL_FORMAT_BGRA8_UNORM_SRGB = 81,
    GLUON_PIXEL_FORMAT_RGB10A2_UNORM = 90,
    GLUON_PIXEL_FORMAT_BGR10A2_UNORM = 94,
    GLUON_PIXEL_FORMAT_RGBA16_FLOAT = 115,
};

typedef enum {
    GLUON_PIPELINE_PASSTHROUGH = 0,
    GLUON_PIPELINE_SUBSTITUTE = 1,
} gluon_pipeline_action_t;

/// Returns true when pixel_format is one of the drawable formats supported by overlay pipelines.
bool gluon_overlay_format_supported(uint32_t pixel_format);

/// Returns true when fn_name belongs to Valve's overlay shaders ("steamoverlay_*").
bool gluon_overlay_is_overlay_shader(const char *fn_name);

/// Decides whether an overlay render pipeline compiled for pipeline_format must be substituted for target_format.
gluon_pipeline_action_t gluon_overlay_select_pipeline_variant(
    uint32_t pipeline_format,
    uint32_t target_format,
    bool is_overlay_pipeline);

/// Returns a replacement fragment shader name for target_format, or NULL to keep orig_fragment_fn.
const char *gluon_overlay_shader_for_format(uint32_t target_format, const char *orig_fragment_fn);

/// Returns true when an NSEventType should be blocked from reaching the game while the overlay is active.
bool gluon_overlay_should_block_event(int overlay_active, uint32_t event_type);

typedef enum {
    GLUON_PIPELINE_TRACKING_INACTIVE = 0,
    GLUON_PIPELINE_TRACKING_ACTIVE = 1,
} gluon_pipeline_tracking_state_t;

/// Returns true when encoder tracking is active (an overlay pipeline has been observed).
bool gluon_pipeline_tracking_is_active(gluon_pipeline_tracking_state_t state);

/// Transitions INACTIVE -> ACTIVE when an overlay pipeline is created. Returns true on transition.
bool gluon_pipeline_tracking_on_overlay_pso(gluon_pipeline_tracking_state_t *state);

/// Returns true when late Metal 3 overlay hooks should be triggered (only for non-OpenGL Metal rendering).
bool gluon_overlay_should_trigger_metal3(bool opengl_present_seen, bool metal3_hooks_already_present);

#endif
