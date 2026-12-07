#include "core/enabler_process.h"

#include <stdbool.h>
#include <string.h>

EnablerProcessRole enabler_classify_process(const char *exec_path, int argc, char *const argv[]) {
    if (!exec_path) return ROLE_IGNORE;
    const char *slash = strrchr(exec_path, '/');
    const char *base = slash ? slash + 1 : exec_path;

    if (strcmp(base, "steam_osx") == 0) {
        bool has_shutdown = false;
        bool has_url = false;
        for (int i = 1; i < argc && argv; i++) {
            if (!argv[i]) continue;
            if (strcmp(argv[i], "-shutdown") == 0) has_shutdown = true;
            if (strncmp(argv[i], "steam://", 8) == 0) has_url = true;
        }
        if (has_shutdown) return ROLE_IGNORE;
        /* Inner Steam.AppBundle/.../steam_osx loads steamclient.dylib and may receive cold-start steam:// URLs. */
        if (strstr(exec_path, "Steam.AppBundle/") != NULL) {
            return ROLE_STEAM_OSX;
        }
        if (has_url) return ROLE_IGNORE;
        return ROLE_STEAM_LAUNCHER;
    }

    if (strcmp(base, "Steam Helper") == 0) {
        for (int i = 1; i < argc && argv; i++) {
            if (argv[i] && strncmp(argv[i], "--type=", 7) == 0) {
                return ROLE_IGNORE;
            }
        }
        return ROLE_STEAM_HELPER;
    }

    return ROLE_IGNORE;
}
