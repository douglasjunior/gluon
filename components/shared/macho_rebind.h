#ifndef GLUON_MACHO_REBIND_H
#define GLUON_MACHO_REBIND_H

#include <mach-o/loader.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    const char *symbol; /* C name, without the leading underscore */
    const void *replacement;
} GluonRebinding;

/* Points every lazy and non-lazy symbol pointer through which the loaded 64-bit image mh calls one of the symbols at
 * its replacement, the way dyld's interposing would. Read-only pages are made writable for the write and get their
 * protection back. Returns how many pointers were changed. */
size_t gluon_macho_rebind(const struct mach_header_64 *mh, intptr_t slide, const GluonRebinding *rebindings,
                          size_t count);

#endif
