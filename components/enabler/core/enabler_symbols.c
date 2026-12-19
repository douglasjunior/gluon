#include "core/enabler_symbols.h"

#include <dlfcn.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

bool enabler_sibling_path(const char *path, const char *name, char *out, size_t out_cap) {
    const char *slash = path ? strrchr(path, '/') : NULL;
    if (!slash || !name || name[0] == '\0' || out_cap == 0) return false;
    int written = snprintf(out, out_cap, "%.*s/%s", (int)(slash - path), path, name);
    return written > 0 && (size_t)written < out_cap;
}

/* Images in dyld's shared cache have no file, so their paths compare as they are. */
static bool same_file(const char *a, const char *b) {
    if (strcmp(a, b) == 0) return true;
    char real_a[PATH_MAX], real_b[PATH_MAX];
    return realpath(a, real_a) && realpath(b, real_b) && strcmp(real_a, real_b) == 0;
}

void *enabler_symbol_in_image(const char *symbol, const char *image_path) {
    void *address = dlsym(RTLD_DEFAULT, symbol);
    Dl_info info;
    if (!address || dladdr(address, &info) == 0 || !info.dli_fname) return NULL;
    return same_file(info.dli_fname, image_path) ? address : NULL;
}
