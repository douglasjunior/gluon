#ifndef GLUON_WEBPATCH_RULES_H
#define GLUON_WEBPATCH_RULES_H

#include "locator/anchor_db.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

_Static_assert(WEBPATCH_ANCHOR_MAX > 0 && WEBPATCH_ANCHOR_MAX <= 32,
               "webpatch bitmask requires 1 <= WEBPATCH_ANCHOR_MAX <= 32");

typedef struct {
    size_t anchors_matched;
    size_t patches_applied;
    uint32_t anchors_found_mask;
    uint32_t anchors_patched_mask;
} WebpatchStats;

typedef enum {
    WEBPATCH_OUTCOME_PENDING = 0,
    WEBPATCH_OUTCOME_OK = 1,
    WEBPATCH_OUTCOME_FAILED = 2,
} WebpatchOutcome;

typedef struct {
    WebpatchOutcome outcome;
    uint32_t required_mask;
    uint32_t patched_mask;
} WebpatchTracker;

bool webpatch_is_target_js_path(const char *path);
bool webpatch_extract_steamui_dir(const char *path, char *out_dir, size_t out_size);
size_t webpatch_required_anchor_count(const AnchorDB *db);

/* Pure JS text patcher. When out_buf == NULL, computes stats without allocating patched output.
 * Caller must free(*out_buf) when *out_buf != NULL. */
bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out_buf, size_t *out_len,
                    WebpatchStats *stats);

/* Initializes tracker for 1..WEBPATCH_ANCHOR_MAX anchors; returns false if anchor_count is invalid. */
bool webpatch_tracker_init(WebpatchTracker *t, size_t anchor_count);
/* Records newly patched anchors; returns true iff outcome transitioned PENDING -> OK. */
bool webpatch_tracker_on_file_patched(WebpatchTracker *t, uint32_t anchors_patched_mask);
/* Evaluates background disk scan; transitions PENDING -> FAILED only when scan_complete is true
 * and at least one required anchor is missing across patched_mask | disk_patchable_mask. */
bool webpatch_tracker_on_verify_complete(WebpatchTracker *t, uint32_t disk_patchable_mask, bool scan_complete);

#endif
