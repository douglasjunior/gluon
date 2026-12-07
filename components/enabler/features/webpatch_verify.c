#include "features/webpatch_verify.h"

#include "core/enabler_io.h"
#include "features/webpatch_rules.h"

#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    dev_t dev;
    ino_t ino;
} VerifyDirId;

typedef struct {
    const AnchorDB *db;
    WebpatchVerifyLimits limits;
    WebpatchOpenRoFn open_ro;
    WebpatchShouldStopFn should_stop;
    void *cb_ctx;
    WebpatchVerifyResult *res;
    VerifyDirId ancestors[WEBPATCH_VERIFY_MAX_DEPTH + 1];
    bool budget_exhausted;
} VerifyWalkCtx;

WebpatchVerifyLimits webpatch_verify_default_limits(void) {
    return (WebpatchVerifyLimits){
        .max_depth = WEBPATCH_VERIFY_MAX_DEPTH,
        .max_files = WEBPATCH_VERIFY_MAX_FILES,
        .max_file_bytes = WEBPATCH_MAX_JS_BYTES,
        .max_total_bytes = WEBPATCH_VERIFY_MAX_TOTAL_BYTES,
    };
}

static bool has_js_extension(const char *name) {
    size_t len = strlen(name);
    return len >= 3 && strcmp(name + len - 3, ".js") == 0;
}

static bool has_ancestor(const VerifyWalkCtx *ctx, size_t depth, dev_t dev, ino_t ino) {
    for (size_t i = 0; i <= depth; i++) {
        if (ctx->ancestors[i].dev == dev && ctx->ancestors[i].ino == ino) return true;
    }
    return false;
}

static bool check_should_stop(VerifyWalkCtx *ctx) {
    if (ctx->res->stopped_early || ctx->budget_exhausted) return true;
    if (ctx->should_stop && ctx->should_stop(ctx->res->disk_mask, ctx->cb_ctx)) {
        ctx->res->stopped_early = true;
        return true;
    }
    return false;
}

static void scan_js_file(VerifyWalkCtx *ctx, const char *path, off_t st_size) {
    if (st_size < 0 || (size_t)st_size > ctx->limits.max_file_bytes) {
        ctx->res->scan_complete = false;
        return;
    }
    size_t file_bytes = (size_t)st_size;
    if (ctx->res->files_scanned >= ctx->limits.max_files ||
        ctx->res->bytes_scanned + file_bytes > ctx->limits.max_total_bytes) {
        ctx->res->scan_complete = false;
        ctx->budget_exhausted = true;
        return;
    }
    if (file_bytes == 0) {
        ctx->res->files_scanned++;
        return;
    }
    int fd = ctx->open_ro(path, ctx->cb_ctx);
    if (fd < 0) {
        ctx->res->scan_complete = false;
        return;
    }
    size_t total = 0;
    char *buf = enabler_read_fd_bounded(fd, ctx->limits.max_file_bytes, &total);
    close(fd);
    if (!buf) {
        ctx->res->scan_complete = false;
        return;
    }
    ctx->res->files_scanned++;
    ctx->res->bytes_scanned += total;

    WebpatchStats stats;
    (void)webpatch_apply(buf, total, ctx->db, NULL, NULL, &stats);
    free(buf);
    ctx->res->disk_mask |= stats.anchors_patched_mask;
}

static void walk_dir(VerifyWalkCtx *ctx, const char *dir_path, size_t depth) {
    if (check_should_stop(ctx)) return;
    DIR *dir = opendir(dir_path);
    if (!dir) {
        ctx->res->scan_complete = false;
        return;
    }
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL && !check_should_stop(ctx)) {
        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
        char child[PATH_MAX];
        int n = snprintf(child, sizeof(child), "%s/%s", dir_path, ent->d_name);
        if (n < 0 || (size_t)n >= sizeof(child)) {
            ctx->res->scan_complete = false;
            continue;
        }
        struct stat sb;
        if (stat(child, &sb) != 0) {
            struct stat lsb;
            if (!(errno == ENOENT && lstat(child, &lsb) == 0 && S_ISLNK(lsb.st_mode))) {
                ctx->res->scan_complete = false;
            }
            continue;
        }
        if (S_ISDIR(sb.st_mode)) {
            if (has_ancestor(ctx, depth, sb.st_dev, sb.st_ino)) continue;
            if (depth >= ctx->limits.max_depth) {
                ctx->res->scan_complete = false;
                continue;
            }
            ctx->ancestors[depth + 1] = (VerifyDirId){.dev = sb.st_dev, .ino = sb.st_ino};
            walk_dir(ctx, child, depth + 1);
        } else if (S_ISREG(sb.st_mode) && has_js_extension(ent->d_name)) {
            scan_js_file(ctx, child, sb.st_size);
        }
    }
    closedir(dir);
}

void webpatch_verify_walk(const char *root_dir, const AnchorDB *db, const WebpatchVerifyLimits *limits,
                          WebpatchOpenRoFn open_ro, WebpatchShouldStopFn should_stop, void *ctx,
                          WebpatchVerifyResult *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    if (!root_dir || !open_ro) return;

    WebpatchVerifyLimits eff = limits ? *limits : webpatch_verify_default_limits();
    if (eff.max_depth > WEBPATCH_VERIFY_MAX_DEPTH) eff.max_depth = WEBPATCH_VERIFY_MAX_DEPTH;

    struct stat root_sb;
    if (stat(root_dir, &root_sb) != 0 || !S_ISDIR(root_sb.st_mode)) return;

    out->scan_complete = true;
    VerifyWalkCtx wctx = {
        .db = db,
        .limits = eff,
        .open_ro = open_ro,
        .should_stop = should_stop,
        .cb_ctx = ctx,
        .res = out,
    };
    wctx.ancestors[0] = (VerifyDirId){.dev = root_sb.st_dev, .ino = root_sb.st_ino};
    walk_dir(&wctx, root_dir, 0);
}
