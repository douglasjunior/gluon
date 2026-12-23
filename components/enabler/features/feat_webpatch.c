#include "features/libc_features.h"

#include "core/enabler_hooks.h"
#include "core/enabler_io.h"
#include "core/enabler_log.h"
#include "core/enabler_report.h"
#include "features/webpatch_rules.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const char k_feature[] = "webpatch";

/* Hook state (see enabler_hooks.h). Steam opens files from several threads, so the tracker is behind a lock. */
static struct {
    const EnablerConfig *cfg;
    const AnchorDB *db;
    pthread_mutex_t lock;
    WebpatchTracker tracker;
    int (*orig_open)(const char *path, int oflag, ...);
    int (*orig_openat)(int fd, const char *path, int oflag, ...);
    FILE *(*orig_fopen)(const char *path, const char *mode);
} g_webpatch = {.lock = PTHREAD_MUTEX_INITIALIZER};

/* An unlinked temporary file with the patched text, standing in for the original descriptor. */
static int open_patched_copy(int orig_fd, const char *data, size_t len) {
    char dir[512];
    size_t dir_len = confstr(_CS_DARWIN_USER_TEMP_DIR, dir, sizeof(dir));
    if (dir_len == 0 || dir_len > sizeof(dir)) return -1;
    char path[600];
    snprintf(path, sizeof(path), "%s/gluon-webpatch.XXXXXX", dir);
    int fd = mkostemp(path, O_CLOEXEC);
    if (fd < 0) return -1;
    unlink(path);

    int status_flags = fcntl(orig_fd, F_GETFL, 0);
    if (status_flags >= 0) (void)fcntl(fd, F_SETFL, status_flags & (O_APPEND | O_NONBLOCK | O_ASYNC));
    size_t written = 0;
    while (written < len) {
        ssize_t n = write(fd, data + written, len - written);
        if (n <= 0) {
            close(fd);
            return -1;
        }
        written += (size_t)n;
    }
    lseek(fd, 0, SEEK_SET);
    return fd;
}

/* Names the anchors a script held without any gate before them. */
static void describe_ungated(uint32_t ungated, char *detail, size_t cap) {
    size_t n = (size_t)snprintf(detail, cap, "no gate found before");
    for (size_t i = 0; i < g_webpatch.db->webpatch_anchor_count && n < cap; i++) {
        if (!(ungated & ((uint32_t)1U << i))) continue;
        n += (size_t)snprintf(detail + n, cap - n, " '%s'", g_webpatch.db->webpatch_anchors[i]);
    }
}

static void record_outcome(uint32_t anchors_seen, uint32_t anchors_patched) {
    pthread_mutex_lock(&g_webpatch.lock);
    WebpatchOutcome decided = webpatch_tracker_on_script(&g_webpatch.tracker, anchors_seen, anchors_patched);
    uint32_t ungated = g_webpatch.tracker.ungated_anchors;
    pthread_mutex_unlock(&g_webpatch.lock);
    if (decided == WEBPATCH_OK) {
        enabler_report_ok(g_webpatch.cfg, k_feature, "all steamui anchors patched");
    } else if (decided == WEBPATCH_FAILED) {
        char detail[256];
        describe_ungated(ungated, detail, sizeof(detail));
        enabler_report_failed(g_webpatch.cfg, k_feature, detail);
    }
}

/* Returns a descriptor to the patched copy of a steamui script that has a gate to replace, or fd itself for any other
 * file. */
static int serve_patched(const char *path, int fd) {
    if (!webpatch_is_steamui_script(path)) return fd;

    size_t len = 0;
    char *text = enabler_read_fd_bounded(fd, WEBPATCH_MAX_JS_BYTES, &len);
    lseek(fd, 0, SEEK_SET);
    if (!text) return fd;
    char *patched = NULL;
    size_t patched_len = 0;
    uint32_t anchors_seen = 0;
    uint32_t anchors_patched = 0;
    bool applied = webpatch_apply(text, len, g_webpatch.db, &patched, &patched_len, &anchors_seen, &anchors_patched);
    free(text);
    /* Running out of memory or failing to write the copy says nothing about the anchors: serve the original and leave
     * the outcome open. */
    if (!applied) {
        gluon_log_error("webpatch: out of memory patching %s", path);
        return fd;
    }
    if (!patched) {
        if (anchors_seen != 0) record_outcome(anchors_seen, 0);
        return fd;
    }
    int patched_fd = open_patched_copy(fd, patched, patched_len);
    free(patched);
    if (patched_fd < 0) {
        gluon_log_error("webpatch: could not write the patched copy of %s", path);
        return fd;
    }
    record_outcome(anchors_seen, anchors_patched);
    close(fd);
    return patched_fd;
}

static mode_t mode_argument(int oflag, va_list ap) {
    return (oflag & O_CREAT) ? (mode_t)va_arg(ap, int) : 0;
}

static int hook_open(const char *path, int oflag, ...) {
    va_list ap;
    va_start(ap, oflag);
    mode_t mode = mode_argument(oflag, ap);
    va_end(ap);
    int fd = g_webpatch.orig_open(path, oflag, mode);
    return (fd >= 0 && (oflag & O_ACCMODE) == O_RDONLY) ? serve_patched(path, fd) : fd;
}

static int hook_openat(int dirfd, const char *path, int oflag, ...) {
    va_list ap;
    va_start(ap, oflag);
    mode_t mode = mode_argument(oflag, ap);
    va_end(ap);
    int fd = g_webpatch.orig_openat(dirfd, path, oflag, mode);
    return (fd >= 0 && (oflag & O_ACCMODE) == O_RDONLY) ? serve_patched(path, fd) : fd;
}

static FILE *hook_fopen(const char *path, const char *mode) {
    bool read_only = mode && mode[0] == 'r' && !strchr(mode, '+');
    if (read_only && webpatch_is_steamui_script(path)) {
        int fd = g_webpatch.orig_open(path, O_RDONLY | O_CLOEXEC, 0);
        if (fd >= 0) {
            fd = serve_patched(path, fd);
            FILE *f = fdopen(fd, mode);
            if (f) return f;
            close(fd);
        }
    }
    return g_webpatch.orig_fopen(path, mode);
}

void feat_webpatch_refuse(const EnablerConfig *cfg, const char *reason) {
    if (!enabler_report_if_disabled(cfg, k_feature)) enabler_report_failed(cfg, k_feature, reason);
}

bool feat_webpatch_init(const EnablerConfig *cfg, const AnchorDB *db) {
    if (enabler_report_if_disabled(cfg, k_feature)) return false;
    if (!db->loaded) return enabler_report_failed(cfg, k_feature, "no usable anchor file");

    g_webpatch.cfg = cfg;
    g_webpatch.db = db;
    webpatch_tracker_init(&g_webpatch.tracker, db);

    const EnablerHookSpec specs[] = {
        {dlsym(RTLD_DEFAULT, "open"), (void *)hook_open, (void **)&g_webpatch.orig_open, "open"},
        {dlsym(RTLD_DEFAULT, "openat"), (void *)hook_openat, (void **)&g_webpatch.orig_openat, "openat"},
        {dlsym(RTLD_DEFAULT, "fopen"), (void *)hook_fopen, (void **)&g_webpatch.orig_fopen, "fopen"},
    };
    char detail[128];
    if (!enabler_install_hooks(specs, sizeof(specs) / sizeof(specs[0]), detail, sizeof(detail))) {
        return enabler_report_failed(cfg, k_feature, detail);
    }
    /* Undecided until Steam opens the scripts that hold the anchors; it may never do so when its UI comes from the
     * cache. */
    enabler_report_pending(cfg, k_feature, "awaiting steamui scripts");
    return true;
}
