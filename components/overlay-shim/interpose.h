#ifndef GLUON_OVERLAY_INTERPOSE_H
#define GLUON_OVERLAY_INTERPOSE_H

#include <mach-o/loader.h>
#include <stdint.h>

/* Applies gameoverlayrenderer.dylib's __interpose entries to every loaded image outside the system, which dyld does
 * not do for a library loaded after launch. */
void gluon_overlay_apply_interposes(void);

/* Applies the same entries to an image loaded later; called from the dyld add-image callback. */
void gluon_overlay_interpose_on_image(const struct mach_header *mh, intptr_t slide);

/* The overlay's replacement for CGLFlushDrawable, or NULL if it has none. */
void *gluon_overlay_get_cgl_flush_drawable(void);

#endif
