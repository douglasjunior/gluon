#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "core/enabler_io.h"
#include "core/enabler_log.h"
#include "features/webpatch_rules.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { WEBPATCH_MAX_JS_BYTES = 64 * 1024 * 1024 };

static const char *k_feature = "webpatch";

static struct {
    const EnablerConfig *cfg;
    const AnchorDB *db;
} g_webpatch;

static int (*orig_open)(const char *path, int oflag, ...) = NULL;
static int (*orig_openat)(int fd, const char *path, int oflag, ...) = NULL;
static FILE *(*orig_fopen)(const char *path, const char *mode) = NULL;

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

static int maybe_patch_fd(const char *path, int orig_fd) {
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
    bool did_patch = webpatch_apply(buf, total, g_webpatch.db, &patched, &patched_len, &stats);
    free(buf);

    if (!did_patch || !patched) {
        const char *base = strrchr(path, '/');
        if (base && strcmp(base + 1, "sp.js") == 0) {
            gluon_log_warn("webpatch: sp.js opened but 0 compatibility UI anchors matched");
        }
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
    return tmp_fd;
}

static int hook_open(const char *path, int oflag, ...) {
    if (!orig_open) return -1;
    mode_t mode = 0;
    if (oflag & O_CREAT) {
        va_list ap;
        va_start(ap, oflag);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    int fd = orig_open(path, oflag, mode);
    if (fd >= 0 && (oflag & O_ACCMODE) == O_RDONLY) {
        return maybe_patch_fd(path, fd);
    }
    return fd;
}

static int hook_openat(int dirfd, const char *path, int oflag, ...) {
    if (!orig_openat) return -1;
    mode_t mode = 0;
    if (oflag & O_CREAT) {
        va_list ap;
        va_start(ap, oflag);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    int fd = orig_openat(dirfd, path, oflag, mode);
    if (fd >= 0 && (oflag & O_ACCMODE) == O_RDONLY) {
        return maybe_patch_fd(path, fd);
    }
    return fd;
}

static FILE *hook_fopen(const char *path, const char *mode) {
    if (!orig_fopen) return NULL;
    if (orig_open && mode && mode[0] == 'r' && !strchr(mode, '+') && webpatch_is_target_js_path(path)) {
        int fd = orig_open(path, O_RDONLY | O_CLOEXEC, 0);
        if (fd >= 0) {
            int pfd = maybe_patch_fd(path, fd);
            FILE *f = fdopen(pfd, mode);
            if (f) return f;
            close(pfd);
        }
    }
    return orig_fopen(path, mode);
}

bool feat_webpatch_init(const EnablerConfig *cfg, const AnchorDB *db) {
    if (enabler_feature_check_disabled(cfg, k_feature)) return false;

    g_webpatch.cfg = cfg;
    g_webpatch.db = db;

    void *p_open = dlsym(RTLD_DEFAULT, "open");
    void *p_openat = dlsym(RTLD_DEFAULT, "openat");
    void *p_fopen = dlsym(RTLD_DEFAULT, "fopen");
    if (!p_open || !p_openat || !p_fopen) {
        return enabler_feature_fail(cfg, k_feature, "symbol not found", "failed to resolve open/openat/fopen");
    }

    const EnablerHookSpec specs[] = {
        {p_open, (void *)hook_open, (void **)&orig_open, "open"},
        {p_openat, (void *)hook_openat, (void **)&orig_openat, "openat"},
        {p_fopen, (void *)hook_fopen, (void **)&orig_fopen, "fopen"},
    };
    if (!enabler_feature_install_hooks(cfg, k_feature, specs, 3)) {
        return false;
    }

    return enabler_feature_ok(cfg, k_feature, "hooks installed");
}
