#ifndef GLUON_OVERLAY_INTERPOSE_H
#define GLUON_OVERLAY_INTERPOSE_H

#include <mach-o/loader.h>
#include <stdint.h>

/* Reads gameoverlayrenderer.dylib's __interpose entries, which dyld does not apply for a library loaded after launch;
 * gluon_overlay_interpose_on_image applies them. */
void gluon_overlay_collect_interposes(void);

/* Applies the entries to an image outside the system; called from the dyld add-image callback, which dyld also runs
 * for every image already loaded when the callback is registered. */
void gluon_overlay_interpose_on_image(const struct mach_header *mh, intptr_t slide);

/* The overlay's replacement for CGLFlushDrawable, or NULL if it has none. */
void *gluon_overlay_get_cgl_flush_drawable(void);

#endif
