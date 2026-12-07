#ifndef GLUON_OVERLAY_INTERPOSE_H
#define GLUON_OVERLAY_INTERPOSE_H

#include <mach-o/loader.h>
#include <stdint.h>

/// Rebinds gameoverlayrenderer.dylib's __interpose entries across loaded non-system images.
void gluon_overlay_apply_interposes(void);

/// Dyld add-image callback handler dispatched from overlay_shim.m.
void gluon_overlay_interpose_on_image(const struct mach_header *mh, intptr_t slide);

/// Returns the overlay's interposed CGLFlushDrawable replacement, or NULL if unavailable.
void *gluon_overlay_get_cgl_flush_drawable(void);

#endif
