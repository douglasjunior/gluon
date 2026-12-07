#include "features/terminate_policy.h"

#include <string.h>

static const char *k_steam_app_marker = "/Steam.app/";
static const char *k_steam_bundle_marker = "/Steam.AppBundle/";
static const char *k_steamapps_common_marker = "/steamapps/common/";

static const char *const k_steam_basenames[] = {
    "steam_osx",
    "Steam Helper",
    "gameoverlayui",
    "ipcserver",
};

static bool is_steam_binary_path(const char *path) {
    if (!path || path[0] == '\0') return false;
    if (strstr(path, k_steam_app_marker) != NULL || strstr(path, k_steam_bundle_marker) != NULL) {
        return true;
    }
    const char *slash = strrchr(path, '/');
    const char *base = slash ? slash + 1 : path;
    for (size_t i = 0; i < sizeof(k_steam_basenames) / sizeof(k_steam_basenames[0]); i++) {
        if (strcmp(base, k_steam_basenames[i]) == 0) return true;
    }
    return false;
}

static bool is_under_dir(const char *path, const char *dir) {
    if (!path || !dir || dir[0] == '\0') return false;
    size_t dlen = strlen(dir);
    while (dlen > 1 && dir[dlen - 1] == '/') dlen--;
    if (strncmp(path, dir, dlen) != 0) return false;
    return path[dlen] == '/' || path[dlen] == '\0';
}

bool terminate_is_safe_process_chain(const char *const *chain_paths, size_t chain_len, const char *gluon_runtime_dir) {
    if (!chain_paths || chain_len == 0) return false;
    if (is_steam_binary_path(chain_paths[0])) return false;

    for (size_t i = 0; i < chain_len; i++) {
        const char *p = chain_paths[i];
        if (!p || p[0] == '\0') continue;
        if (is_steam_binary_path(p)) {
            /* Stop at the Steam parent boundary so Steam's own ancestors never match. */
            break;
        }
        if (is_under_dir(p, gluon_runtime_dir)) {
            return true;
        }
        if (strstr(p, k_steamapps_common_marker) != NULL) {
            return true;
        }
    }
    return false;
}
