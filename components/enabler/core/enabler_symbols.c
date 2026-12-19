#include "core/enabler_symbols.h"

#include <dlfcn.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

void *enabler_symbol_in_image(const char *symbol, const char *image_path) {
    void *address = dlsym(RTLD_DEFAULT, symbol);
    Dl_info info;
    if (!address || dladdr(address, &info) == 0 || !info.dli_fname) return NULL;
    char resolved[PATH_MAX], expected[PATH_MAX];
    if (!realpath(info.dli_fname, resolved) || !realpath(image_path, expected)) return NULL;
    return strcmp(resolved, expected) == 0 ? address : NULL;
}
