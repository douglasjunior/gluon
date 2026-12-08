#include "core/enabler_process.h"

#include <stddef.h>
#include <string.h>

static const char k_client[] = "steam_osx";
static const char k_helper[] = "Steam Helper";
static const char *const k_other_steam_executables[] = {"gameoverlayui", "ipcserver"};
static const char *const k_steam_bundle_markers[] = {"/Steam.app/", "/Steam.AppBundle/"};

static const char *basename_of(const char *path) {
    const char *slash = strrchr(path, '/');
    return slash ? slash + 1 : path;
}

static bool has_argument(int argc, char *const argv[], const char *prefix) {
    for (int i = 1; i < argc && argv; i++) {
        if (argv[i] && strncmp(argv[i], prefix, strlen(prefix)) == 0) return true;
    }
    return false;
}

EnablerProcessRole enabler_classify_process(const char *exec_path, int argc, char *const argv[]) {
    if (!exec_path) return ROLE_IGNORE;
    const char *name = basename_of(exec_path);
    if (strcmp(name, k_client) == 0) {
        /* `steam_osx -shutdown` only asks the running client to quit. */
        if (has_argument(argc, argv, "-shutdown")) return ROLE_IGNORE;
        /* The client itself may be cold-started with a steam:// URL; the launcher with a URL only forwards it. */
        if (strstr(exec_path, "/Steam.AppBundle/")) return ROLE_STEAM_OSX;
        return has_argument(argc, argv, "steam://") ? ROLE_IGNORE : ROLE_STEAM_LAUNCHER;
    }
    if (strcmp(name, k_helper) == 0) {
        /* Typed helpers (--type=gpu-process, renderer, ...) do not load the steamui scripts. */
        return has_argument(argc, argv, "--type=") ? ROLE_IGNORE : ROLE_STEAM_HELPER;
    }
    return ROLE_IGNORE;
}

bool steam_path_is_client(const char *path) {
    if (!path) return false;
    const char *name = basename_of(path);
    return strcmp(name, k_client) == 0 || strcmp(name, k_helper) == 0;
}

bool steam_path_is_steam_binary(const char *path) {
    if (!path || path[0] == '\0') return false;
    for (size_t i = 0; i < sizeof(k_steam_bundle_markers) / sizeof(k_steam_bundle_markers[0]); i++) {
        if (strstr(path, k_steam_bundle_markers[i])) return true;
    }
    if (steam_path_is_client(path)) return true;
    const char *name = basename_of(path);
    for (size_t i = 0; i < sizeof(k_other_steam_executables) / sizeof(k_other_steam_executables[0]); i++) {
        if (strcmp(name, k_other_steam_executables[i]) == 0) return true;
    }
    return false;
}
