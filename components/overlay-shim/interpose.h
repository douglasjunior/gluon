#ifndef GLUON_OVERLAY_INTERPOSE_H
#define GLUON_OVERLAY_INTERPOSE_H

#include <mach-o/loader.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    const char *symbol_name;
    void *replacement;
} GluonInterposeEntry;

typedef bool (*GluonWriteSlotFn)(void **slot, const void *value, void *ctx);

/// Rebinds gameoverlayrenderer.dylib's __interpose entries across loaded non-system images.
void gluon_overlay_apply_interposes(void);

/// Dyld add-image callback handler dispatched from overlay_shim.m.
void gluon_overlay_interpose_on_image(const struct mach_header *mh, intptr_t slide);

/// Returns the overlay's interposed CGLFlushDrawable replacement, or NULL if unavailable.
void *gluon_overlay_get_cgl_flush_drawable(void);

/// Rebinds lazy/non-lazy symbol pointers in a single 64-bit Mach-O image using write_fn.
size_t gluon_overlay_rebind_macho_image(const struct mach_header_64 *mh, intptr_t slide,
                                        const GluonInterposeEntry *entries, size_t entry_count,
                                        GluonWriteSlotFn write_fn, void *write_ctx);

#endif
