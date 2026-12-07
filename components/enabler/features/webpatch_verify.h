#ifndef GLUON_WEBPATCH_VERIFY_H
#define GLUON_WEBPATCH_VERIFY_H

#include "locator/anchor_db.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum {
    WEBPATCH_MAX_JS_BYTES = 32 * 1024 * 1024,
    WEBPATCH_VERIFY_MAX_TOTAL_BYTES = 128 * 1024 * 1024,
    WEBPATCH_VERIFY_MAX_FILES = 1024,
    WEBPATCH_VERIFY_MAX_DEPTH = 8,
    WEBPATCH_VERIFY_DELAY_SEC = 5,
};

typedef int (*WebpatchOpenRoFn)(const char *path, void *ctx);
typedef bool (*WebpatchShouldStopFn)(uint32_t disk_mask, void *ctx);

typedef struct {
    size_t max_depth;
    size_t max_files;
    size_t max_file_bytes;
    size_t max_total_bytes;
} WebpatchVerifyLimits;

typedef struct {
    uint32_t disk_mask;
    bool scan_complete;
    bool stopped_early;
    size_t files_scanned;
    size_t bytes_scanned;
} WebpatchVerifyResult;

/* Returns the default bounded limits for steamui disk verification. */
WebpatchVerifyLimits webpatch_verify_default_limits(void);

/* Walks root_dir (following symlinks with cycle detection) and checks whether all required
 * webpatch anchors are patchable on disk. Marks scan_complete = false if any bound is hit
 * or a file/directory cannot be read, so transient/bounded runs never produce false failures. */
void webpatch_verify_walk(const char *root_dir, const AnchorDB *db, const WebpatchVerifyLimits *limits,
                          WebpatchOpenRoFn open_ro, WebpatchShouldStopFn should_stop, void *ctx,
                          WebpatchVerifyResult *out);

#endif
