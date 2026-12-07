#include "core/enabler_config.h"
#include "core/enabler_feature.h"
#include "core/enabler_log.h"
#include "core/enabler_process.h"
#include "core/enabler_status.h"
#include "features/enabler_features.h"
#include "locator/anchor_db.h"
#include "locator/macho_scan.h"
#include "locator/steamclient_locate.h"

#include <crt_externs.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

static EnablerConfig g_cfg;
static AnchorDB g_db;
static SteamclientCtx g_sc_ctx;
static pthread_mutex_t g_sc_lock = PTHREAD_MUTEX_INITIALIZER;
static bool g_sc_initialized = false;

typedef struct {
    const char *name;
    bool (*init)(const EnablerConfig *cfg, SteamclientCtx *ctx);
} SteamclientFeatureDesc;

static const SteamclientFeatureDesc k_steamclient_features[] = {
    {"compat_enable", feat_compat_enable_init},
    {"oslist_override", feat_oslist_override_init},
    {"compat_webui", feat_compat_webui_init},
    {"terminate_fallback", feat_terminate_init},
};

static void report_all_steamclient_blocked(const char *detail) {
    size_t count = sizeof(k_steamclient_features) / sizeof(k_steamclient_features[0]);
    for (size_t i = 0; i < count; i++) {
        const char *name = k_steamclient_features[i].name;
        if (!enabler_feature_check_disabled(&g_cfg, name)) {
            enabler_feature_fail(&g_cfg, name, detail, detail);
        }
    }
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
                steamclient_locate_all(&sc, &g_db, &g_sc_ctx);
                size_t count = sizeof(k_steamclient_features) / sizeof(k_steamclient_features[0]);
                for (size_t i = 0; i < count; i++) {
                    const char *fname = k_steamclient_features[i].name;
                    bool ok = k_steamclient_features[i].init(&g_cfg, &g_sc_ctx);
                    if (strcmp(fname, "compat_enable") == 0) {
                        if (ok) {
                            g_sc_ctx.compat_enable_state = FEAT_STATE_OK;
                        } else if (enabler_config_is_disabled(&g_cfg, fname)) {
                            g_sc_ctx.compat_enable_state = FEAT_STATE_DISABLED;
                        } else {
                            g_sc_ctx.compat_enable_state = FEAT_STATE_FAILED;
                        }
                    }
                }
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
        gluon_log_info("init: steam_osx build=%s argc=%d", g_cfg.steam_build, argc);
    }

    char anchor_err[192];
    if (!anchor_db_load(g_cfg.anchors_dir, g_cfg.steam_build, &g_db, anchor_err, sizeof(anchor_err))) {
        gluon_log_warn("no validated anchor file for Steam build '%s' (%s; binary hooks disabled)",
                       g_cfg.steam_build, anchor_err);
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
