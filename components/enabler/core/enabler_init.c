#include "core/enabler_config.h"
#include "core/enabler_log.h"
#include "core/enabler_process.h"
#include "core/enabler_report.h"
#include "core/enabler_status.h"
#include "features/libc_features.h"
#include "features/steamclient_features.h"
#include "features/steamservice_features.h"
#include "locator/anchor_db.h"
#include "locator/macho_scan.h"
#include "locator/steamclient_locate.h"

#include <crt_externs.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

static EnablerConfig g_cfg;
static AnchorDB g_db;
static SteamclientCtx g_sc_ctx;
static pthread_mutex_t g_sc_lock = PTHREAD_MUTEX_INITIALIZER;
static atomic_bool g_sc_initialized = false;
static atomic_bool g_svc_initialized = false;

/* Hooking synchronously inside dyld's add-image callback (serialized by g_sc_lock) runs after
 * steamclient.dylib is mapped and slid, before dlopen returns and before any thread executes its code. */
static void init_steamclient_features(const struct mach_header_64 *hdr, int64_t slide) {
    pthread_mutex_lock(&g_sc_lock);
    if (!atomic_load_explicit(&g_sc_initialized, memory_order_relaxed)) {
        atomic_store_explicit(&g_sc_initialized, true, memory_order_release);
        if (!g_db.validated) {
            gluon_log_error("steamclient.dylib: refusing binary hooks on unvalidated Steam build '%s'",
                            g_cfg.steam_build);
            steamclient_features_refuse(&g_cfg, "unvalidated steam build");
        } else {
            MachoImage sc;
            if (macho_image_from_header(hdr, slide, &sc)) {
                gluon_log_info("steamclient.dylib loaded (slide=0x%llx)", (unsigned long long)sc.slide);
                steamclient_locate_all(&sc, &g_db, &g_sc_ctx);
                steamclient_features_install(&g_cfg, &g_sc_ctx);
            } else {
                gluon_log_error("steamclient.dylib loaded but __TEXT/__cstring sections missing");
                steamclient_features_refuse(&g_cfg, "steamclient sections missing");
            }
        }
    }
    pthread_mutex_unlock(&g_sc_lock);
}

/* steamclient.dylib loads steamservice.dylib later; same timing as above (serialized by g_sc_lock). */
static void init_steamservice_features(const struct mach_header_64 *hdr, int64_t slide) {
    pthread_mutex_lock(&g_sc_lock);
    if (!atomic_load_explicit(&g_svc_initialized, memory_order_relaxed)) {
        atomic_store_explicit(&g_svc_initialized, true, memory_order_release);
        MachoImage svc;
        if (!g_db.validated) {
            feat_ceg_servicecall_refuse(&g_cfg, "unvalidated steam build");
        } else if (!macho_image_from_header(hdr, slide, &svc)) {
            feat_ceg_servicecall_refuse(&g_cfg, "steamservice sections missing");
        } else {
            feat_ceg_servicecall_init(&g_cfg, &g_db, &svc);
        }
    }
    pthread_mutex_unlock(&g_sc_lock);
}

static void on_dyld_image_added(const struct mach_header *mh, intptr_t vmaddr_slide) {
    if (!mh) return;
    bool sc_done = atomic_load_explicit(&g_sc_initialized, memory_order_acquire);
    bool svc_done = atomic_load_explicit(&g_svc_initialized, memory_order_acquire);
    if (sc_done && svc_done) return;
    Dl_info info;
    if (dladdr(mh, &info) == 0 || !info.dli_fname) return;
    if (!sc_done && strstr(info.dli_fname, "steamclient.dylib")) {
        init_steamclient_features((const struct mach_header_64 *)mh, (int64_t)vmaddr_slide);
    } else if (!svc_done && strstr(info.dli_fname, "steamservice.dylib")) {
        init_steamservice_features((const struct mach_header_64 *)mh, (int64_t)vmaddr_slide);
    }
}

__attribute__((constructor)) static void gluon_enabler_init(void) {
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
        gluon_log_warn("no validated anchor file for Steam build '%s' (%s; binary hooks disabled)", g_cfg.steam_build,
                       anchor_err);
    } else {
        gluon_log_info("loaded anchor file for Steam build %s", g_cfg.steam_build);
    }

    if (role == ROLE_STEAM_LAUNCHER) {
        feat_spawn_filter_init(&g_cfg);
    } else if (role == ROLE_STEAM_OSX) {
        enabler_status_write_start(g_cfg.status_file, "steam_osx", g_cfg.steam_build);
        feat_spawn_filter_init(&g_cfg);
        _dyld_register_func_for_add_image(on_dyld_image_added);
    } else if (role == ROLE_STEAM_HELPER) {
        enabler_status_write_start(g_cfg.status_file, "steam_helper", g_cfg.steam_build);
        feat_spawn_filter_init(&g_cfg);
        feat_webpatch_init(&g_cfg, &g_db);
    }
}
