#include "overlay_loader.h"

#include <dlfcn.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

static atomic_bool g_loaded = false;

static void log_line(const char *what, const char *path, const char *error) {
    fprintf(stderr, "gluon: overlay: loader: %s %s%s%s\n", what, path, error ? ": " : "", error ? error : "");
    fflush(stderr);
}

static int load_list(const char *libraries) {
    int loaded = 0;
    char *list = strdup(libraries);
    char *cursor = list;
    char *path;

    while (list != NULL && (path = strsep(&cursor, ":")) != NULL) {
        if (*path == '\0') continue;
        if (dlopen(path, RTLD_NOW | RTLD_GLOBAL) != NULL) {
            log_line("loaded", path, NULL);
            loaded++;
        } else {
            log_line("cannot load", path, dlerror());
        }
    }
    free(list);
    return loaded;
}

static int load_shim(const char *shim) {
    void *already = dlopen(shim, RTLD_NOW | RTLD_GLOBAL | RTLD_NOLOAD);
    if (already != NULL) {
        dlclose(already);
        return 0;
    }
    if (dlopen(shim, RTLD_NOW | RTLD_GLOBAL) != NULL) {
        log_line("loaded", shim, NULL);
        return 1;
    }
    log_line("cannot load", shim, dlerror());
    return 0;
}

int gluon_overlay_load(const char *libraries, const char *shim) {
    if (atomic_exchange(&g_loaded, true)) return 0;

    int loaded = 0;
    if (libraries != NULL && *libraries != '\0') loaded += load_list(libraries);
    if (shim != NULL && *shim != '\0') loaded += load_shim(shim);

    void (*install)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "gluon_overlay_shim_install");
    if (install != NULL) install();
    return loaded;
}

bool gluon_overlay_is_wine_program(const char *program) {
    static const char k_windows_directory[] = "windows\\";
    if (program == NULL || strlen(program) < 3 + sizeof k_windows_directory - 1) return false;
    return program[1] == ':' && program[2] == '\\' &&
           strncasecmp(program + 3, k_windows_directory, sizeof k_windows_directory - 1) == 0;
}
