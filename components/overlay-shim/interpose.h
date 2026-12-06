#ifndef GLUON_OVERLAY_INTERPOSE_H
#define GLUON_OVERLAY_INTERPOSE_H

/// Rebinds gameoverlayrenderer.dylib's __interpose entries across loaded non-system images and future image loads.
void gluon_overlay_apply_interposes(void);

/// Returns the overlay's interposed CGLFlushDrawable replacement, or NULL if unavailable.
void *gluon_overlay_get_cgl_flush_drawable(void);

#endif
