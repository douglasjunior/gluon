#ifndef GLUON_OVERLAY_POLICY_H
#define GLUON_OVERLAY_POLICY_H

#import <AppKit/NSEvent.h>
#import <Metal/MTLPixelFormat.h>
#import <stdbool.h>

typedef enum {
    GLUON_PIPELINE_PASSTHROUGH = 0,
    GLUON_PIPELINE_SUBSTITUTE = 1,
} GluonPipelineAction;

/* Whether the overlay's pipelines can be rebuilt for drawables of this format. */
bool gluon_overlay_format_supported(MTLPixelFormat format);

/* Whether a shader function belongs to Valve's overlay ("steamoverlay_*"). */
bool gluon_overlay_is_overlay_shader(const char *fn_name);

/* Whether an overlay pipeline built for pipeline_format must be swapped for one built for target_format. */
GluonPipelineAction gluon_overlay_select_pipeline_variant(MTLPixelFormat pipeline_format, MTLPixelFormat target_format);

/* The fragment shader to use instead of orig_fragment_fn for target_format, or NULL to keep it. */
const char *gluon_overlay_shader_for_format(MTLPixelFormat target_format, const char *orig_fragment_fn);

/* Whether an event must not reach the game while the overlay is open. */
bool gluon_overlay_should_block_event(bool overlay_active, NSEventType type);

#endif
