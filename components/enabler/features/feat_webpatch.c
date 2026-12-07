#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "core/enabler_io.h"
#include "core/enabler_log.h"
#include "core/enabler_status.h"
#include "features/webpatch_rules.h"

#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

enum {
    WEBPATCH_MAX_JS_BYTES = 64 * 1024 * 1024,
    WEBPATCH_MAX_VERIFY_DEPTH = 4,
};

static const char *k_feature = "webpatch";

/* C POSIX hooks (open/openat/fopen) carry no user-data parameter, so this single struct is the
 * sole entry point from hook trampolines into webpatch state owned for the process lifetime. */
typedef struct {
    const EnablerConfig *cfg;
    const AnchorDB *db;
    pthread_mutex_t lock;
    WebpatchTracker tracker;
    bool verify_started;
    char steamui_dir[512];
    int (*orig_open)(const char *path, int oflag, ...);
    int (*orig_openat)(int fd, const char *path, int oflag, ...);
    FILE *(*orig_fopen)(const char *path, const char *mode);
} WebpatchHookState;

static WebpatchHookState g_webpatch_hook = {
    .lock = PTHREAD_MUTEX_INITIALIZER,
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

static bool verify_should_stop(WebpatchHookState *st, uint32_t disk_mask) {
    pthread_mutex_lock(&st->lock);
    bool stop = (st->tracker.outcome != WEBPATCH_OUTCOME_PENDING) ||
                ((disk_mask & st->tracker.required_mask) == st->tracker.required_mask);
    pthread_mutex_unlock(&st->lock);
    return stop;
}

static bool has_js_extension(const char *name) {
    size_t len = strlen(name);
    return len >= 3 && strcmp(name + len - 3, ".js") == 0;
}

static void verify_scan_file(WebpatchHookState *st, const char *path, uint32_t *disk_mask) {
    if (!st->orig_open) return;
    int fd = st->orig_open(path, O_RDONLY | O_CLOEXEC, 0);
    if (fd < 0) return;

    size_t total = 0;
    char *buf = enabler_read_fd_bounded(fd, WEBPATCH_MAX_JS_BYTES, &total);
    close(fd);
    if (!buf) return;

    WebpatchStats stats;
    (void)webpatch_apply(buf, total, st->db, NULL, NULL, &stats);
    free(buf);
    *disk_mask |= stats.anchors_patched_mask;
}

static void verify_walk_dir(WebpatchHookState *st, const char *dir_path, int depth, uint32_t *disk_mask) {
    if (depth > WEBPATCH_MAX_VERIFY_DEPTH || verify_should_stop(st, *disk_mask)) return;
    DIR *dir = opendir(dir_path);
    if (!dir) return;

    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL) {
        if (verify_should_stop(st, *disk_mask)) break;
        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;

        char child[1024];
        int n = snprintf(child, sizeof(child), "%s/%s", dir_path, ent->d_name);
        if (n < 0 || (size_t)n >= sizeof(child)) continue;

        struct stat sb;
        if (lstat(child, &sb) != 0) continue;
        if (S_ISDIR(sb.st_mode)) {
            verify_walk_dir(st, child, depth + 1, disk_mask);
        } else if (S_ISREG(sb.st_mode) && has_js_extension(ent->d_name)) {
            verify_scan_file(st, child, disk_mask);
        }
    }
    closedir(dir);
}

static void *verify_steamui_thread(void *arg) {
    WebpatchHookState *st = (WebpatchHookState *)arg;
    char dir[sizeof(st->steamui_dir)];
    pthread_mutex_lock(&st->lock);
    snprintf(dir, sizeof(dir), "%s", st->steamui_dir);
    pthread_mutex_unlock(&st->lock);

    uint32_t disk_mask = 0;
    verify_walk_dir(st, dir, 0, &disk_mask);

    pthread_mutex_lock(&st->lock);
    bool became_failed = webpatch_tracker_on_verify_complete(&st->tracker, disk_mask);
    pthread_mutex_unlock(&st->lock);

    if (became_failed) {
        (void)enabler_feature_fail(st->cfg, k_feature, "required steamui anchors not found",
                                   "required steamui anchors not found");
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
        pthread_mutex_lock(&st->lock);
        bool err_fail = webpatch_tracker_on_error(&st->tracker);
        pthread_mutex_unlock(&st->lock);
        if (err_fail) {
            (void)enabler_feature_fail(st->cfg, k_feature, "memfd create failed", "failed to create patched memfd");
        }
        return orig_fd;
    }

    close(orig_fd);
    gluon_log_info("webpatch: patched %s (%zu gates, %zu anchors)", path, stats.patches_applied, stats.anchors_matched);
    pthread_mutex_lock(&st->lock);
    bool became_ok = webpatch_tracker_on_file_patched(&st->tracker, stats.anchors_patched_mask);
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

    g_webpatch_hook.cfg = cfg;
    g_webpatch_hook.db = db;
    webpatch_tracker_init(&g_webpatch_hook.tracker, webpatch_required_anchor_count(db));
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
