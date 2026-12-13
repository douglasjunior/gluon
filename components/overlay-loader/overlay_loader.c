#include "overlay_loader.h"

#include "gluon_log.h"

#include <dlfcn.h>
#include <limits.h>
#include <stdatomic.h>
#include <stdio.h>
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

/* True when `path` is `directory` followed by `separator` and at least one more character. */
static bool is_inside(const char *path, const char *directory, char separator, bool ignore_case) {
    size_t length = strlen(directory);
    while (length > 0 && directory[length - 1] == separator) length--;
    int different = ignore_case ? strncasecmp(path, directory, length) : strncmp(path, directory, length);
    return different == 0 && path[length] == separator && path[length + 1] != '\0';
}

bool gluon_overlay_windows_path_is_inside(const char *program, const char *directory) {
    return is_set(program) && is_set(directory) && is_inside(program, directory, '\\', true);
}

bool gluon_overlay_unix_path_is_inside(const char *program, const char *directory) {
    char resolved_program[PATH_MAX], resolved_directory[PATH_MAX];
    if (!is_set(program) || !is_set(directory)) return false;
    if (realpath(program, resolved_program) == NULL) snprintf(resolved_program, sizeof resolved_program, "%s", program);
    if (realpath(directory, resolved_directory) == NULL) {
        snprintf(resolved_directory, sizeof resolved_directory, "%s", directory);
    }
    return is_inside(resolved_program, resolved_directory, '/', false);
}

/* Wine names a program the way it was started: by the Windows path of a program found through Wine, by the Unix path
 * of one started by its Unix path (the game, as Steam starts it). */
static const char *directory_for(const GluonOverlayConfig *config, const char *program, bool *is_inside_game) {
    if (!is_set(program)) {
        *is_inside_game = false;
        return config->windows_game_directory;
    }
    if (program[0] == '/') {
        *is_inside_game = gluon_overlay_unix_path_is_inside(program, config->unix_game_directory);
        return config->unix_game_directory;
    }
    *is_inside_game = gluon_overlay_windows_path_is_inside(program, config->windows_game_directory);
    return config->windows_game_directory;
}

void gluon_overlay_load(const GluonOverlayConfig *config, const char *program) {
    bool inside;
    const char *directory;

    if (atomic_exchange(&g_started, true)) return;
    if (!is_set(config->libraries) && !is_set(config->shim)) return;
    if (!is_set(config->windows_game_directory) && !is_set(config->unix_game_directory)) {
        gluon_log(LOG_AREA, "no game directory, the overlay is not loaded");
        return;
    }
    directory = directory_for(config, program, &inside);
    if (!inside) {
        gluon_log(LOG_AREA, "%s is not inside the game directory %s, the overlay is not loaded",
                  is_set(program) ? program : "(no program)",
                  is_set(directory) ? directory : "(none for this path form)");
        return;
    }

    if (is_set(config->libraries)) load_list(config->libraries);
    if (is_set(config->shim)) load_shim(config->shim);

    void (*install)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "gluon_overlay_shim_install");
    if (install != NULL) install();
}
