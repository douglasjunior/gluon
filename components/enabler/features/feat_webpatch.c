#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "core/enabler_io.h"
#include "core/enabler_log.h"
#include "features/webpatch_rules.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { WEBPATCH_MAX_JS_BYTES = 64 * 1024 * 1024 };

static const char *k_feature = "webpatch";

/* C POSIX hooks (open/openat/fopen) carry no user-data parameter, so this single struct is the
 * sole entry point from hook trampolines into webpatch state owned for the process lifetime. */
typedef struct {
    const EnablerConfig *cfg;
    const AnchorDB *db;
    pthread_mutex_t lock;
    WebpatchState outcome;
    int (*orig_open)(const char *path, int oflag, ...);
    int (*orig_openat)(int fd, const char *path, int oflag, ...);
    FILE *(*orig_fopen)(const char *path, const char *mode);
} WebpatchHookState;

static WebpatchHookState g_webpatch_hook = {
    .lock = PTHREAD_MUTEX_INITIALIZER,
    .outcome = WEBPATCH_STATE_PENDING,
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

static void report_webpatch_outcome(WebpatchHookState *st, const char *path, bool did_patch) {
    if (did_patch) {
        pthread_mutex_lock(&st->lock);
        WebpatchReport rep = webpatch_state_on_result(&st->outcome, true, false, false);
        pthread_mutex_unlock(&st->lock);
        if (rep == WEBPATCH_REPORT_OK) {
            enabler_feature_ok(st->cfg, k_feature, "patched steamui JS");
        }
        return;
    }

    const char *slash = strrchr(path, '/');
    if (!slash || strcmp(slash + 1, "sp.js") != 0) return;

    pthread_mutex_lock(&st->lock);
    bool still_pending = (st->outcome == WEBPATCH_STATE_PENDING);
    pthread_mutex_unlock(&st->lock);
    if (!still_pending) return;

    char dir[1024];
    size_t dir_len = (size_t)(slash - path);
    bool any_sibling = false;
    if (dir_len > 0 && dir_len < sizeof(dir)) {
        memcpy(dir, path, dir_len);
        dir[dir_len] = '\0';
        any_sibling = webpatch_dir_has_match(dir, "sp.js", st->db, st->orig_open);
    }

    pthread_mutex_lock(&st->lock);
    WebpatchReport rep = webpatch_state_on_result(&st->outcome, false, true, any_sibling);
    pthread_mutex_unlock(&st->lock);
    if (rep == WEBPATCH_REPORT_FAILED) {
        enabler_feature_fail(st->cfg, k_feature, "sp.js anchors not matched",
                             "sp.js opened and no steamui/*.js chunk matched compatibility UI anchors");
    }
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
        report_webpatch_outcome(st, path, false);
        lseek(orig_fd, 0, SEEK_SET);
        return orig_fd;
    }

    int tmp_fd = create_mem_fd_with_contents(orig_fd, patched, patched_len);
    free(patched);
    if (tmp_fd < 0) {
        lseek(orig_fd, 0, SEEK_SET);
        return orig_fd;
    }

    close(orig_fd);
    gluon_log_info("webpatch: patched %s (%zu gates, %zu anchors)", path, stats.patches_applied, stats.anchors_matched);
    report_webpatch_outcome(st, path, true);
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

    gluon_log_info("webpatch: hooks installed (awaiting steamui JS)");
    return true;
}
