#ifndef GLUON_ENABLER_IO_H
#define GLUON_ENABLER_IO_H

#include <stddef.h>

/* Reads up to max_bytes from path into a NUL-terminated heap buffer (caller frees).
 * Returns NULL on open/read error, empty file, or size > max_bytes. */
char *enabler_read_file_bounded(const char *path, size_t max_bytes, size_t *out_len);

#endif
