#ifndef GLUON_MACHO_IDENTITY_H
#define GLUON_MACHO_IDENTITY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* An image's LC_UUID: the linker derives it from the image's content, so it names one exact build of a binary. */
typedef struct {
    uint8_t bytes[16];
} MachoUuid;

enum { MACHO_UUID_TEXT_BYTES = 37 }; /* "XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX" and its NUL */

/* The UUID of a 64-bit image. available bounds the reads for a header read from disk; 0 for an image dyld loaded. */
struct mach_header_64;
bool macho_uuid_from_header(const struct mach_header_64 *hdr, size_t available, MachoUuid *out);

/* Where the arm64 image starts in a thin or universal Mach-O file, read from the file's first head_size bytes.
 * out_size is the slice's size, or 0 for a thin file (the image runs to the end of the file). */
bool macho_arm64_slice_range(const uint8_t *head, size_t head_size, uint64_t *out_offset, uint64_t *out_size);

/* The UUID of the arm64 image of the Mach-O file at path, reading only its headers. */
bool macho_file_arm64_uuid(const char *path, MachoUuid *out);

/* The name of the symbol the stub at stub_vmaddr of a 64-bit image read from disk jumps to ("_GetOSType"), from the
 * image's indirect symbol table; NULL when stub_vmaddr is not a stub. The name points into image. */
const char *macho_stub_import_name(const uint8_t *image, size_t image_size, uint64_t stub_vmaddr);

/* Upper-case text form, as dwarfdump --uuid prints it. */
bool macho_uuid_parse(const char *text, MachoUuid *out);
void macho_uuid_format(const MachoUuid *uuid, char out[MACHO_UUID_TEXT_BYTES]);
bool macho_uuid_equal(const MachoUuid *a, const MachoUuid *b);

#endif
