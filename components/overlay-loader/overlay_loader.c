#include "overlay_loader.h"

#include "gluon_log.h"

#include <dlfcn.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#define LOG_AREA "overlay: loader"

static atomic_bool g_started = false;

static bool is_set(const char *text) {
    return text != NULL && *text != '\0';
}

static void log_load(const char *what, const char *path, const char *error) {
    if (error != NULL) {
        gluon_log(LOG_AREA, "%s %s: %s", what, path, error);
    } else {
        gluon_log(LOG_AREA, "%s %s", what, path);
    }
}

static void load_list(const char *libraries) {
    char *list = strdup(libraries);
    char *cursor = list;
    char *path;

    while (list != NULL && (path = strsep(&cursor, ":")) != NULL) {
        if (*path == '\0') continue;
        if (dlopen(path, RTLD_NOW | RTLD_GLOBAL) != NULL) {
            log_load("loaded", path, NULL);
        } else {
            log_load("cannot load", path, dlerror());
        }
    }
    free(list);
}

static void load_shim(const char *shim) {
    void *already = dlopen(shim, RTLD_NOW | RTLD_GLOBAL | RTLD_NOLOAD);
    if (already != NULL) {
        dlclose(already);
        return;
    }
    if (dlopen(shim, RTLD_NOW | RTLD_GLOBAL) != NULL) {
        log_load("loaded", shim, NULL);
    } else {
        log_load("cannot load", shim, dlerror());
    }
}

bool gluon_overlay_path_is_inside(const char *program, const char *directory) {
    if (!is_set(program) || !is_set(directory)) return false;
    size_t length = strlen(directory);
    while (length > 0 && directory[length - 1] == '\\') length--;
    return strncasecmp(program, directory, length) == 0 && program[length] == '\\' && program[length + 1] != '\0';
}

void gluon_overlay_load(const GluonOverlayConfig *config, const char *program) {
    if (atomic_exchange(&g_started, true)) return;
    if (!is_set(config->libraries) && !is_set(config->shim)) return;
    if (!is_set(config->game_directory)) {
        gluon_log(LOG_AREA, "no game directory, the overlay is not loaded");
        return;
    }
    if (!gluon_overlay_path_is_inside(program, config->game_directory)) return;

    if (is_set(config->libraries)) load_list(config->libraries);
    if (is_set(config->shim)) load_shim(config->shim);

    void (*install)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "gluon_overlay_shim_install");
    if (install != NULL) install();
}
