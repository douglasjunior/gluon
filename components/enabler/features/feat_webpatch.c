#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "core/enabler_io.h"
#include "core/enabler_log.h"
#include "core/enabler_status.h"
#include "features/webpatch_rules.h"
#include "features/webpatch_verify.h"

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static const char *k_feature = "webpatch";

/* C POSIX hooks (open/openat/fopen) carry no user-data parameter, so this single struct is the
 * sole entry point from hook trampolines into webpatch state owned for the process lifetime. */
typedef struct {
    const EnablerConfig *cfg;
    const AnchorDB *db;
    pthread_mutex_t lock;
    pthread_cond_t cond;
    WebpatchTracker tracker;
    bool verify_started;
    char steamui_dir[512];
    int (*orig_open)(const char *path, int oflag, ...);
    int (*orig_openat)(int fd, const char *path, int oflag, ...);
    FILE *(*orig_fopen)(const char *path, const char *mode);
} WebpatchHookState;

static WebpatchHookState g_webpatch_hook = {
    .lock = PTHREAD_MUTEX_INITIALIZER,
    .cond = PTHREAD_COND_INITIALIZER,
    .tracker = {.outcome = WEBPATCH_OUTCOME_PENDING},
};

static int create_mem_fd_with_contents(int orig_fd, const char *data, size_t len) {
    char tmpdir[512];
    size_t tlen = confstr(_CS_DARWIN_USER_TEMP_DIR, tmpdir, sizeof(tmpdir));
    if (tlen == 0 || tlen >= sizeof(tmpdir)) {
        const char *env_tmp = getenv("TMPDIR");
        snprintf(tmpdir, sizeof(tmpdir), "%s", (env_tmp && env_tmp[0] != '\0') ? env_tmp : "/tmp");
    }
    size_t dlen = strlen(tmpdir);
    if (dlen > 1 && tmpdir[dlen - 1] == '/') tmpdir[dlen - 1] = '\0';

    char tmpl[600];
    snprintf(tmpl, sizeof(tmpl), "%s/gluon-webpatch.XXXXXX", tmpdir);
    int tmp_fd = mkostemp(tmpl, O_CLOEXEC);
    if (tmp_fd < 0) return -1;
    unlink(tmpl);

    int orig_fl = fcntl(orig_fd, F_GETFL, 0);
    if (orig_fl >= 0) {
        (void)fcntl(tmp_fd, F_SETFL, orig_fl & (O_APPEND | O_NONBLOCK | O_ASYNC));
    }
    (void)fcntl(tmp_fd, F_SETFD, FD_CLOEXEC);

    size_t written = 0;
    while (written < len) {
        ssize_t w = write(tmp_fd, data + written, len - written);
        if (w <= 0) break;
        written += (size_t)w;
    }
    if (written != len) {
        close(tmp_fd);
        return -1;
    }
    lseek(tmp_fd, 0, SEEK_SET);
    return tmp_fd;
}

static int verify_open_ro(const char *path, void *ctx) {
    WebpatchHookState *st = (WebpatchHookState *)ctx;
    if (!st->orig_open) return -1;
    return st->orig_open(path, O_RDONLY | O_CLOEXEC, 0);
}

static bool verify_should_stop(uint32_t disk_mask, void *ctx) {
    WebpatchHookState *st = (WebpatchHookState *)ctx;
    pthread_mutex_lock(&st->lock);
    bool stop = (st->tracker.outcome != WEBPATCH_OUTCOME_PENDING) ||
                (((st->tracker.patched_mask | disk_mask) & st->tracker.required_mask) == st->tracker.required_mask);
    pthread_mutex_unlock(&st->lock);
    return stop;
}

static bool wait_for_verify_grace(WebpatchHookState *st) {
    static const uint64_t k_ns_per_sec = 1000000000ULL;
    uint64_t start_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    uint64_t end_ns = start_ns + (uint64_t)WEBPATCH_VERIFY_DELAY_SEC * k_ns_per_sec;

    pthread_mutex_lock(&st->lock);
    while (st->tracker.outcome == WEBPATCH_OUTCOME_PENDING) {
        uint64_t now_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (now_ns >= end_ns) break;
        uint64_t rem_ns = end_ns - now_ns;
        struct timespec rel = {
            .tv_sec = (time_t)(rem_ns / k_ns_per_sec),
            .tv_nsec = (long)(rem_ns % k_ns_per_sec),
        };
        if (pthread_cond_timedwait_relative_np(&st->cond, &st->lock, &rel) == ETIMEDOUT) break;
    }
    bool still_pending = (st->tracker.outcome == WEBPATCH_OUTCOME_PENDING);
    pthread_mutex_unlock(&st->lock);
    return still_pending;
}

static void *verify_steamui_thread(void *arg) {
    WebpatchHookState *st = (WebpatchHookState *)arg;
    if (!wait_for_verify_grace(st)) return NULL;

    char dir[sizeof(st->steamui_dir)];
    pthread_mutex_lock(&st->lock);
    snprintf(dir, sizeof(dir), "%s", st->steamui_dir);
    pthread_mutex_unlock(&st->lock);

    WebpatchVerifyLimits limits = webpatch_verify_default_limits();
    WebpatchVerifyResult res;
    webpatch_verify_walk(dir, st->db, &limits, verify_open_ro, verify_should_stop, st, &res);

    pthread_mutex_lock(&st->lock);
    bool became_failed = webpatch_tracker_on_verify_complete(&st->tracker, res.disk_mask, res.scan_complete);
    pthread_mutex_unlock(&st->lock);

    if (became_failed) {
        (void)enabler_feature_fail(st->cfg, k_feature, "required steamui anchors not found",
                                   "required steamui anchors not found");
    } else if (!res.scan_complete && !res.stopped_early) {
        gluon_log_info("webpatch: disk verification bounded/inconclusive (%zu files, %zu bytes); staying pending",
                       res.files_scanned, res.bytes_scanned);
    }
    return NULL;
}

static void maybe_start_verifier(WebpatchHookState *st, const char *path) {
    pthread_mutex_lock(&st->lock);
    bool should_start = (st->tracker.outcome == WEBPATCH_OUTCOME_PENDING && !st->verify_started &&
                         webpatch_extract_steamui_dir(path, st->steamui_dir, sizeof(st->steamui_dir)));
    if (should_start) st->verify_started = true;
    pthread_mutex_unlock(&st->lock);
    if (!should_start) return;

    pthread_attr_t attr;
    if (pthread_attr_init(&attr) != 0) {
        pthread_mutex_lock(&st->lock);
        st->verify_started = false;
        pthread_mutex_unlock(&st->lock);
        return;
    }
    (void)pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_t tid;
    if (pthread_create(&tid, &attr, verify_steamui_thread, st) != 0) {
        pthread_mutex_lock(&st->lock);
        st->verify_started = false;
        pthread_mutex_unlock(&st->lock);
    }
    (void)pthread_attr_destroy(&attr);
}

static int maybe_patch_fd(WebpatchHookState *st, const char *path, int orig_fd) {
    if (orig_fd < 0 || !webpatch_is_target_js_path(path)) return orig_fd;

    lseek(orig_fd, 0, SEEK_SET);
    size_t total = 0;
    char *buf = enabler_read_fd_bounded(orig_fd, WEBPATCH_MAX_JS_BYTES, &total);
    if (!buf) {
        lseek(orig_fd, 0, SEEK_SET);
        return orig_fd;
    }

    char *patched = NULL;
    size_t patched_len = 0;
    WebpatchStats stats;
    bool did_patch = webpatch_apply(buf, total, st->db, &patched, &patched_len, &stats);
    free(buf);

    if (!did_patch || !patched) {
        lseek(orig_fd, 0, SEEK_SET);
        maybe_start_verifier(st, path);
        return orig_fd;
    }

    int tmp_fd = create_mem_fd_with_contents(orig_fd, patched, patched_len);
    free(patched);
    if (tmp_fd < 0) {
        lseek(orig_fd, 0, SEEK_SET);
        gluon_log_error("webpatch: failed to create patched memfd for %s", path);
        return orig_fd;
    }

    close(orig_fd);
    gluon_log_info("webpatch: patched %s (%zu gates, %zu anchors)", path, stats.patches_applied, stats.anchors_matched);
    pthread_mutex_lock(&st->lock);
    bool became_ok = webpatch_tracker_on_file_patched(&st->tracker, stats.anchors_patched_mask);
    if (became_ok) (void)pthread_cond_signal(&st->cond);
    pthread_mutex_unlock(&st->lock);
    if (became_ok) {
        (void)enabler_feature_ok(st->cfg, k_feature, "all steamui anchors patched");
    } else {
        maybe_start_verifier(st, path);
    }
    return tmp_fd;
}

static int hook_open(const char *path, int oflag, ...) {
    if (!g_webpatch_hook.orig_open) return -1;
    mode_t mode = 0;
    if (oflag & O_CREAT) {
        va_list ap;
        va_start(ap, oflag);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    int fd = g_webpatch_hook.orig_open(path, oflag, mode);
    if (fd >= 0 && (oflag & O_ACCMODE) == O_RDONLY) {
        return maybe_patch_fd(&g_webpatch_hook, path, fd);
    }
    return fd;
}

static int hook_openat(int dirfd, const char *path, int oflag, ...) {
    if (!g_webpatch_hook.orig_openat) return -1;
    mode_t mode = 0;
    if (oflag & O_CREAT) {
        va_list ap;
        va_start(ap, oflag);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    int fd = g_webpatch_hook.orig_openat(dirfd, path, oflag, mode);
    if (fd >= 0 && (oflag & O_ACCMODE) == O_RDONLY) {
        return maybe_patch_fd(&g_webpatch_hook, path, fd);
    }
    return fd;
}

static FILE *hook_fopen(const char *path, const char *mode) {
    if (!g_webpatch_hook.orig_fopen) return NULL;
    if (g_webpatch_hook.orig_open && mode && mode[0] == 'r' && !strchr(mode, '+') &&
        webpatch_is_target_js_path(path)) {
        int fd = g_webpatch_hook.orig_open(path, O_RDONLY | O_CLOEXEC, 0);
        if (fd >= 0) {
            int pfd = maybe_patch_fd(&g_webpatch_hook, path, fd);
            FILE *f = fdopen(pfd, mode);
            if (f) return f;
            close(pfd);
        }
    }
    return g_webpatch_hook.orig_fopen(path, mode);
}

bool feat_webpatch_init(const EnablerConfig *cfg, const AnchorDB *db) {
    if (enabler_feature_check_disabled(cfg, k_feature)) return false;
    if (!db || !db->validated) {
        gluon_log_error("webpatch: refusing UI patching on unvalidated Steam build '%s'", cfg->steam_build);
        return enabler_feature_fail(cfg, k_feature, "unvalidated steam build", "unvalidated steam build");
    }

    g_webpatch_hook.cfg = cfg;
    g_webpatch_hook.db = db;
    if (!webpatch_tracker_init(&g_webpatch_hook.tracker, webpatch_required_anchor_count(db))) {
        return enabler_feature_fail(cfg, k_feature, "invalid webpatch anchor count",
                                    "invalid webpatch anchor count");
    }
    g_webpatch_hook.verify_started = false;

    void *p_open = dlsym(RTLD_DEFAULT, "open");
    void *p_openat = dlsym(RTLD_DEFAULT, "openat");
    void *p_fopen = dlsym(RTLD_DEFAULT, "fopen");
    if (!p_open || !p_openat || !p_fopen) {
        return enabler_feature_fail(cfg, k_feature, "symbol not found", "failed to resolve open/openat/fopen");
    }

    const EnablerHookSpec specs[] = {
        {p_open, (void *)hook_open, (void **)&g_webpatch_hook.orig_open, "open"},
        {p_openat, (void *)hook_openat, (void **)&g_webpatch_hook.orig_openat, "openat"},
        {p_fopen, (void *)hook_fopen, (void **)&g_webpatch_hook.orig_fopen, "fopen"},
    };
    if (!enabler_feature_install_hooks(cfg, k_feature, specs, 3)) {
        return false;
    }

    /* Initial status is "pending" (neither ok nor failed) until all required steamui anchors
     * are patched in memory or the background verifier establishes that an anchor is missing. */
    enabler_status_write_feature(cfg->status_file, k_feature, "pending", cfg->steam_build,
                                 "awaiting steamui JS");
    gluon_log_info("webpatch: hooks installed (awaiting steamui JS)");
    return true;
}
