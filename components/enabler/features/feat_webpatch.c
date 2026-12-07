#include "features/enabler_features.h"

#include "core/enabler_log.h"
#include "core/enabler_status.h"
#include "dobby.h"
#include "features/webpatch_rules.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const char *k_feature = "webpatch";

static EnablerConfig g_cfg;
static AnchorDB g_db;
static bool g_any_chunk_patched = false;
static bool g_reported_spjs_failure = false;

static int (*orig_open)(const char *path, int oflag, ...) = NULL;
static int (*orig_openat)(int fd, const char *path, int oflag, ...) = NULL;
static FILE *(*orig_fopen)(const char *path, const char *mode) = NULL;

static int maybe_patch_fd(const char *path, int orig_fd) {
    if (orig_fd < 0 || !webpatch_is_target_js_path(path)) return orig_fd;

    off_t end = lseek(orig_fd, 0, SEEK_END);
    if (end <= 0 || end > 64 * 1024 * 1024) {
        lseek(orig_fd, 0, SEEK_SET);
        return orig_fd;
    }
    lseek(orig_fd, 0, SEEK_SET);

    size_t len = (size_t)end;
    char *buf = (char *)malloc(len + 1);
    if (!buf) return orig_fd;

    size_t total = 0;
    while (total < len) {
        ssize_t n = read(orig_fd, buf + total, len - total);
        if (n <= 0) break;
        total += (size_t)n;
    }
    buf[total] = '\0';

    char *patched = NULL;
    size_t patched_len = 0;
    WebpatchStats stats;
    bool did_patch = webpatch_apply(buf, total, &g_db, &patched, &patched_len, &stats);
    free(buf);

    if (!did_patch || !patched) {
        const char *base = strrchr(path, '/');
        if (base && strcmp(base + 1, "sp.js") == 0 && !g_any_chunk_patched && !g_reported_spjs_failure) {
            g_reported_spjs_failure = true;
            gluon_log_error("webpatch: sp.js opened but 0 compatibility UI anchors matched");
            enabler_status_write_feature(g_cfg.status_file, k_feature, "failed", g_cfg.steam_build,
                                         "sp.js anchors not matched");
        }
        lseek(orig_fd, 0, SEEK_SET);
        return orig_fd;
    }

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
    if (tmp_fd < 0) {
        free(patched);
        lseek(orig_fd, 0, SEEK_SET);
        return orig_fd;
    }
    unlink(tmpl);

    int orig_fl = fcntl(orig_fd, F_GETFL, 0);
    if (orig_fl >= 0) {
        (void)fcntl(tmp_fd, F_SETFL, orig_fl & (O_APPEND | O_NONBLOCK | O_ASYNC));
    }
    (void)fcntl(tmp_fd, F_SETFD, FD_CLOEXEC);

    size_t written = 0;
    while (written < patched_len) {
        ssize_t w = write(tmp_fd, patched + written, patched_len - written);
        if (w <= 0) break;
        written += (size_t)w;
    }
    free(patched);

    if (written != patched_len) {
        close(tmp_fd);
        lseek(orig_fd, 0, SEEK_SET);
        return orig_fd;
    }

    lseek(tmp_fd, 0, SEEK_SET);
    close(orig_fd);
    g_any_chunk_patched = true;
    if (g_reported_spjs_failure) {
        g_reported_spjs_failure = false;
        enabler_status_write_feature(g_cfg.status_file, k_feature, "ok", g_cfg.steam_build, "chunk patched");
    }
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
    if (enabler_config_is_disabled(cfg, k_feature)) {
        enabler_status_write_feature(cfg->status_file, k_feature, "skipped", cfg->steam_build, "disabled by env");
        return false;
    }

    g_cfg = *cfg;
    g_db = *db;

    void *p_open = dlsym(RTLD_DEFAULT, "open");
    void *p_openat = dlsym(RTLD_DEFAULT, "openat");
    void *p_fopen = dlsym(RTLD_DEFAULT, "fopen");
    if (!p_open || !p_openat || !p_fopen) {
        gluon_log_error("webpatch: failed to resolve open/openat/fopen");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "symbol not found");
        return false;
    }

    if (DobbyHook(p_open, (void *)hook_open, (void **)&orig_open) != 0) {
        orig_open = NULL;
        gluon_log_error("webpatch: DobbyHook open failed");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }
    if (DobbyHook(p_openat, (void *)hook_openat, (void **)&orig_openat) != 0) {
        DobbyDestroy(p_open);
        orig_open = NULL;
        orig_openat = NULL;
        gluon_log_error("webpatch: DobbyHook openat failed");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }
    if (DobbyHook(p_fopen, (void *)hook_fopen, (void **)&orig_fopen) != 0) {
        DobbyDestroy(p_openat);
        DobbyDestroy(p_open);
        orig_fopen = NULL;
        orig_openat = NULL;
        orig_open = NULL;
        gluon_log_error("webpatch: DobbyHook fopen failed");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }

    gluon_log_info("webpatch: hooks installed (%zu anchors)", g_db.webpatch_anchor_count);
    enabler_status_write_feature(cfg->status_file, k_feature, "ok", cfg->steam_build, "hooks installed");
    return true;
}
