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
    ROLE_STEAM_LAUNCHER,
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

static bool is_control_invocation(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        if (!argv[i]) continue;
        if (strcmp(argv[i], "-shutdown") == 0 || strncmp(argv[i], "steam://", 8) == 0) {
            return true;
        }
    }
    return false;
}

static ProcessRole classify_process(const char *exec_path) {
    const char *base = path_base(exec_path);
    int argc = *_NSGetArgc();
    char **argv = *_NSGetArgv();
    if (strcmp(base, "steam_osx") == 0) {
        if (is_control_invocation(argc, argv)) {
            return ROLE_IGNORE;
        }
        /* Outer /Applications/Steam.app/Contents/MacOS/steam_osx spawns Steam.AppBundle/.../steam_osx.
         * Only the inner Steam.AppBundle process loads steamclient.dylib and owns the session start event. */
        if (strstr(exec_path, "Steam.AppBundle/") != NULL) {
            return ROLE_STEAM_OSX;
        }
        return ROLE_STEAM_LAUNCHER;
    }
    if (strcmp(base, "Steam Helper") == 0) {
        for (int i = 1; i < argc; i++) {
            if (argv[i] && strncmp(argv[i], "--type=", 7) == 0) {
                return ROLE_IGNORE;
            }
        }
        return ROLE_STEAM_HELPER;
    }
    return ROLE_IGNORE;
}

static void report_steamclient_feature_blocked(const char *feature, const char *detail) {
    if (enabler_config_is_disabled(&g_cfg, feature)) {
        enabler_status_write_feature(g_cfg.status_file, feature, "skipped", g_cfg.steam_build, "disabled by env");
    } else {
        enabler_status_write_feature(g_cfg.status_file, feature, "failed", g_cfg.steam_build, detail);
    }
}

static void report_all_steamclient_blocked(const char *detail) {
    report_steamclient_feature_blocked("compat_enable", detail);
    report_steamclient_feature_blocked("oslist_override", detail);
    report_steamclient_feature_blocked("compat_webui", detail);
    report_steamclient_feature_blocked("terminate_fallback", detail);
}

static bool is_dyld_image_loaded(const char *substring) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, substring) != NULL) return true;
    }
    return false;
}

/* Hooking synchronously inside dyld's add-image callback (serialized by g_sc_lock) runs after
 * steamclient.dylib is mapped and slid, before dlopen returns and before any thread executes its code. */
static void init_steamclient_features(void) {
    pthread_mutex_lock(&g_sc_lock);
    if (!g_sc_initialized && is_dyld_image_loaded("steamclient.dylib")) {
        g_sc_initialized = true;
        if (!g_db.validated) {
            gluon_log_error("steamclient.dylib: refusing binary hooks on unvalidated Steam build '%s'",
                            g_cfg.steam_build);
            report_all_steamclient_blocked("unvalidated steam build");
        } else {
            MachoImage sc;
            if (macho_image_find("steamclient.dylib", &sc)) {
                gluon_log_info("steamclient.dylib loaded (slide=0x%llx)", (unsigned long long)sc.slide);
                feat_compat_enable_init(&g_cfg, &g_db, &sc);
                feat_oslist_override_init(&g_cfg, &g_db, &sc);
                feat_compat_webui_init(&g_cfg, &g_db, &sc);
                feat_terminate_init(&g_cfg, &g_db, &sc);
            } else {
                gluon_log_error("steamclient.dylib loaded but __TEXT/__cstring sections missing");
                report_all_steamclient_blocked("steamclient sections missing");
            }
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
        gluon_log_warn("no validated anchor file for Steam build '%s' (binary hooks disabled)", g_cfg.steam_build);
    } else {
        gluon_log_info("loaded anchor file for Steam build %s", g_cfg.steam_build);
    }

    if (role == ROLE_STEAM_LAUNCHER) {
        feat_spawn_filter_init(&g_cfg);
    } else if (role == ROLE_STEAM_OSX) {
        enabler_status_reset_and_write_start(g_cfg.status_file, "steam_osx", g_cfg.steam_build);
        feat_spawn_filter_init(&g_cfg);
        _dyld_register_func_for_add_image(on_dyld_image_added);
    } else if (role == ROLE_STEAM_HELPER) {
        enabler_status_write_start(g_cfg.status_file, "steam_helper", g_cfg.steam_build);
        feat_spawn_filter_init(&g_cfg);
        feat_webpatch_init(&g_cfg, &g_db);
    }
}
