#include "core/crash_guard.h"
#include "core/enabler_config.h"
#include "core/enabler_log.h"
#include "core/enabler_process.h"
#include "core/enabler_report.h"
#include "core/enabler_status.h"
#include "features/libc_features.h"
#include "features/steamclient_features.h"
#include "features/steamservice_features.h"
#include "locator/anchor_db.h"
#include "locator/macho_identity.h"
#include "locator/macho_scan.h"
#include "locator/steamclient_locate.h"

#include <crt_externs.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static EnablerConfig g_cfg;
static AnchorDB g_db;
static SteamclientCtx g_sc_ctx;
static const char k_no_reference[] = "no usable anchor file";
static const char k_crashed[] = "Steam crashed twice in a row with this untested build hooked";
static pthread_mutex_t g_sc_lock = PTHREAD_MUTEX_INITIALIZER;
static atomic_bool g_sc_initialized = false;
static atomic_bool g_svc_initialized = false;

/* What the status lines say from here on is about the image dyld mapped: it is the one the locators search and the
 * features hook, whatever the file on disk was when this process started. */
static void identify_loaded_steamclient(const struct mach_header_64 *hdr) {
    MachoUuid loaded;
    bool read = macho_uuid_from_header(hdr, 0, &loaded);
    enabler_steam_build_identify(&g_cfg.build, &g_db, read ? &loaded : NULL);
    if (g_cfg.build.tested) return;
    if (!read) {
        gluon_log_warn("cannot read the UUID of the loaded steamclient.dylib: trying the anchor file of Steam build %s "
                       "on it",
                       g_cfg.build.reference_build);
        return;
    }
    gluon_log_warn("steamclient.dylib %s is not the tested Steam build %s: trying its anchor file on it",
                   g_cfg.build.steamclient_uuid, g_cfg.build.reference_build);
}

/* The LC_UUID of the enabler itself: what changes with every build of it. */
static bool enabler_uuid(char out[MACHO_UUID_TEXT_BYTES]) {
    Dl_info info;
    MachoUuid uuid;
    if (dladdr(&g_cfg, &info) == 0 || !macho_uuid_from_header(info.dli_fbase, 0, &uuid)) return false;
    macho_uuid_format(&uuid, out);
    return true;
}

/* The key of what this process would hook, for the crash guard. None for a tested build, which is exempt (a crash
 * there is no sign that the reference does not fit), or when nothing identifies the build or the enabler. */
static bool crash_guard_key(CrashGuardKey *key) {
    if (g_cfg.build.tested || g_cfg.build.reference_build[0] == '\0' || g_cfg.build.steamclient_uuid[0] == '\0') {
        return false;
    }
    if (!enabler_uuid(key->enabler_uuid)) {
        gluon_log_warn("crash guard: cannot identify the enabler; a crash loop would not be stopped");
        return false;
    }
    snprintf(key->steamclient_uuid, sizeof(key->steamclient_uuid), "%s", g_cfg.build.steamclient_uuid);
    snprintf(key->reference_build, sizeof(key->reference_build), "%s", g_cfg.build.reference_build);
    return true;
}

/* steam_osx's decision, taken in its constructor on the steamclient.dylib on disk, so it stands before any process it
 * starts reads it. It is for this whole start: should the mapped image differ (Steam replaced the file in between), the
 * next start judges the new one. Written by the constructor only. */
static struct {
    CrashGuardKey key;
    CrashGuardProcess self;
    bool guarded; /* whether an attempt is to be recorded */
    bool admitted;
} g_guard = {.admitted = true};

static void decide_hooks(void) {
    if (!crash_guard_key(&g_guard.key)) return;
    if (!crash_guard_current_process(&g_guard.self)) {
        gluon_log_warn("crash guard: cannot identify this process; a crash loop would not be stopped");
        return;
    }
    g_guard.admitted = crash_guard_decide(g_cfg.crash_guard_file, g_cfg.crash_dumps_dir, &g_guard.key, g_guard.self);
    g_guard.guarded = g_guard.admitted;
    if (!g_guard.admitted) {
        gluon_log_error("crash guard: not hooking this Steam build; delete '%s' to try again", g_cfg.crash_guard_file);
    }
}

/* Hooking synchronously inside dyld's add-image callback (serialized by g_sc_lock) runs after
 * steamclient.dylib is mapped and slid, before dlopen returns and before any thread executes its code. */
static void init_steamclient_features(const struct mach_header_64 *hdr, int64_t slide) {
    pthread_mutex_lock(&g_sc_lock);
    if (!atomic_load_explicit(&g_sc_initialized, memory_order_relaxed)) {
        atomic_store_explicit(&g_sc_initialized, true, memory_order_release);
        if (!g_db.loaded) {
            steamclient_features_refuse(&g_cfg, k_no_reference);
        } else {
            identify_loaded_steamclient(hdr);
            MachoImage sc;
            if (!g_guard.admitted) {
                steamclient_features_refuse(&g_cfg, k_crashed);
            } else if (macho_image_from_header(hdr, slide, &sc)) {
                gluon_log_info("steamclient.dylib loaded (slide=0x%llx)", (unsigned long long)sc.slide);
                if (g_guard.guarded) {
                    crash_guard_record_attempt(g_cfg.crash_guard_file, g_cfg.crash_dumps_dir, &g_guard.key,
                                               g_guard.self);
                }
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
        if (!g_db.loaded) {
            feat_ceg_servicecall_refuse(&g_cfg, k_no_reference);
        } else if (!g_guard.admitted) {
            feat_ceg_servicecall_refuse(&g_cfg, k_crashed);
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

/* Loads the reference anchor file and says whether it was tested on the steamclient.dylib on disk, the one this
 * process loads. The locators decide what works on any other. */
static void load_reference(void) {
    char reason[192];
    if (!anchor_db_load_reference(g_cfg.anchors_dir, &g_db, reason, sizeof(reason))) {
        gluon_log_warn("%s; binary hooks disabled", reason);
    }
    MachoUuid uuid;
    bool read = macho_file_arm64_uuid(g_cfg.steamclient_path, &uuid);
    if (!read) gluon_log_warn("cannot read the UUID of '%s'", g_cfg.steamclient_path);
    enabler_steam_build_identify(&g_cfg.build, &g_db, read ? &uuid : NULL);
    if (g_db.loaded && read) {
        gluon_log_info("reference: Steam build %s; steamclient.dylib %s is %s", g_cfg.build.reference_build,
                       g_cfg.build.steamclient_uuid, g_cfg.build.tested ? "that build" : "untested");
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

    load_reference();

    if (role == ROLE_STEAM_OSX) {
        gluon_log_info("init: steam_osx argc=%d", argc);
    }

    if (role == ROLE_STEAM_LAUNCHER) {
        feat_spawn_filter_init(&g_cfg);
    } else if (role == ROLE_STEAM_OSX) {
        decide_hooks();
        enabler_status_write_start(g_cfg.status_file, "steam_osx", &g_cfg.build);
        feat_spawn_filter_init(&g_cfg);
        _dyld_register_func_for_add_image(on_dyld_image_added);
    } else if (role == ROLE_STEAM_HELPER) {
        enabler_status_write_start(g_cfg.status_file, "steam_helper", &g_cfg.build);
        feat_spawn_filter_init(&g_cfg);
        /* The UI changes offer what only steam_osx's hooks make work, so they follow its decision. */
        CrashGuardKey key;
        if (crash_guard_key(&key) && crash_guard_refused(g_cfg.crash_guard_file, &key)) {
            feat_webpatch_refuse(&g_cfg, k_crashed);
        } else {
            feat_webpatch_init(&g_cfg, &g_db);
        }
    }
}
