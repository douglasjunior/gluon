#ifndef GLUON_WEBPATCH_RULES_H
#define GLUON_WEBPATCH_RULES_H

#include "locator/anchor_db.h"

#include <stdbool.h>
#include <stddef.h>

typedef struct {
    size_t anchors_matched;
    size_t patches_applied;
} WebpatchStats;

typedef enum {
    WEBPATCH_STATE_PENDING = 0,
    WEBPATCH_STATE_OK,
    WEBPATCH_STATE_FAILED,
} WebpatchState;

typedef enum {
    WEBPATCH_REPORT_NONE = 0,
    WEBPATCH_REPORT_OK,
    WEBPATCH_REPORT_FAILED,
} WebpatchReport;

bool webpatch_is_target_js_path(const char *path);

/* Pure JS text patcher. Caller must free(*out_buf) when *out_buf != NULL. */
bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out_buf, size_t *out_len,
                    WebpatchStats *stats);

/* Transitions webpatch outcome once per Steam start (PENDING -> OK | FAILED, never flips). */
WebpatchReport webpatch_state_on_result(WebpatchState *state, bool patched, bool is_sp_js, bool any_sibling_matches);

/* Scans steamui_dir (excluding skip_basename) using open_fn to check if any sibling .js chunk matches. */
bool webpatch_dir_has_match(const char *steamui_dir, const char *skip_basename, const AnchorDB *db,
                            int (*open_fn)(const char *, int, ...));

#endif
