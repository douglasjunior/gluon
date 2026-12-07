#include "core/enabler_config.h"
#include "core/enabler_log.h"
#include "core/enabler_status.h"
#include "features/enabler_features.h"
#include "locator/anchor_db.h"
#include "locator/macho_scan.h"

#include <crt_externs.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

typedef enum {
    ROLE_IGNORE = 0,
    ROLE_STEAM_OSX,
    ROLE_STEAM_HELPER
} ProcessRole;

static EnablerConfig g_cfg;
static AnchorDB g_db;
static pthread_mutex_t g_sc_lock = PTHREAD_MUTEX_INITIALIZER;
static bool g_sc_initialized = false;

static const char *path_base(const char *path) {
    const char *s = strrchr(path, '/');
    return s ? s + 1 : path;
}

static ProcessRole classify_process(const char *exec_path) {
    const char *base = path_base(exec_path);
    if (strcmp(base, "steam_osx") == 0) {
        return ROLE_STEAM_OSX;
    }
    if (strcmp(base, "Steam Helper") == 0) {
        int argc = *_NSGetArgc();
        char **argv = *_NSGetArgv();
        for (int i = 1; i < argc; i++) {
            if (argv[i] && strncmp(argv[i], "--type=", 7) == 0) {
                return ROLE_IGNORE;
            }
        }
        return ROLE_STEAM_HELPER;
    }
    return ROLE_IGNORE;
}

static void init_steamclient_features(void) {
    pthread_mutex_lock(&g_sc_lock);
    if (!g_sc_initialized) {
        MachoImage sc;
        if (macho_image_find("steamclient.dylib", &sc)) {
            g_sc_initialized = true;
            gluon_log_info("steamclient.dylib loaded (slide=0x%llx)", (unsigned long long)sc.slide);
            feat_compat_enable_init(&g_cfg, &g_db, &sc);
            feat_oslist_override_init(&g_cfg, &g_db, &sc);
            feat_compat_webui_init(&g_cfg, &g_db, &sc);
            feat_terminate_init(&g_cfg, &g_db, &sc);
        }
    }
    pthread_mutex_unlock(&g_sc_lock);
}

static void on_dyld_image_added(const struct mach_header *mh, intptr_t vmaddr_slide) {
    (void)mh;
    (void)vmaddr_slide;
    if (!g_sc_initialized) {
        init_steamclient_features();
    }
}

__attribute__((constructor))
static void gluon_enabler_init(void) {
    char exec_path[1024];
    uint32_t size = sizeof(exec_path);
    if (_NSGetExecutablePath(exec_path, &size) != 0) return;

    ProcessRole role = classify_process(exec_path);
    if (role == ROLE_IGNORE) return;

    enabler_config_load(&g_cfg, exec_path);
    gluon_log_init(g_cfg.log_setting);

    bool used_fallback = false;
    anchor_db_load(g_cfg.anchors_dir, g_cfg.steam_build, &g_db, &used_fallback);
    if (used_fallback) {
        gluon_log_warn("no anchor file for Steam build '%s', using built-in structural anchors", g_cfg.steam_build);
    } else {
        gluon_log_info("loaded anchor file for Steam build %s", g_cfg.steam_build);
    }

    if (role == ROLE_STEAM_OSX) {
        enabler_status_write_start(g_cfg.status_file, "steam_osx", g_cfg.steam_build);
        feat_spawn_filter_init(&g_cfg);
        _dyld_register_func_for_add_image(on_dyld_image_added);
    } else if (role == ROLE_STEAM_HELPER) {
        enabler_status_write_start(g_cfg.status_file, "steam_helper", g_cfg.steam_build);
        feat_spawn_filter_init(&g_cfg);
        feat_webpatch_init(&g_cfg, &g_db);
    }
}
