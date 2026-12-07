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

static EnablerConfig g_cfg;
static AnchorDB g_db;
static pthread_mutex_t g_sc_lock = PTHREAD_MUTEX_INITIALIZER;
static bool g_sc_initialized = false;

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

    int argc = *_NSGetArgc();
    char **argv = *_NSGetArgv();
    EnablerProcessRole role = enabler_classify_process(exec_path, argc, argv);
    if (role == ROLE_IGNORE) return;

    enabler_config_load(&g_cfg, exec_path);
    gluon_log_init(g_cfg.log_setting);

    if (role == ROLE_STEAM_OSX) {
        gluon_log_info("init: steam_osx path=%s argc=%d arg1=%s arg2=%s",
                       exec_path, argc,
                       argc > 1 && argv[1] ? argv[1] : "",
                       argc > 2 && argv[2] ? argv[2] : "");
    }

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
