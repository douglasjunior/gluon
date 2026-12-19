#ifndef GLUON_ENABLER_SYMBOLS_H
#define GLUON_ENABLER_SYMBOLS_H

#include <stdbool.h>
#include <stddef.h>

/* The path of the file named name in the folder of path. False when path has no folder or out_cap is too small. */
bool enabler_sibling_path(const char *path, const char *name, char *out, size_t out_cap);

/* The address of symbol when dyld resolves it to the image at image_path (the same file, through any link); NULL when
 * it resolves to another image or not at all. The image-added callback may call it: dlsym and dladdr take no lock that
 * callback holds, and realpath only reads the file system (dlopen there could deadlock). */
void *enabler_symbol_in_image(const char *symbol, const char *image_path);

#endif
