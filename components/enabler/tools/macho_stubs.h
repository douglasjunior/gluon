#ifndef GLUON_MACHO_STUBS_H
#define GLUON_MACHO_STUBS_H

#include <stddef.h>
#include <stdint.h>

/* Read from a Mach-O file on disk by anchor_probe; the enabler never needs it inside Steam. */

/* The name of the symbol the stub at stub_vmaddr of a 64-bit image read from disk jumps to ("_GetOSType"), from the
 * image's indirect symbol table; NULL when stub_vmaddr is not a stub. The name points into image. */
const char *macho_stub_import_name(const uint8_t *image, size_t image_size, uint64_t stub_vmaddr);

#endif
