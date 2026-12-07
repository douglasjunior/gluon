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
    WEBPATCH_STATE_UNPATCHED = 0,
    WEBPATCH_STATE_PATCHED = 1,
} WebpatchState;

bool webpatch_is_target_js_path(const char *path);

/* Pure JS text patcher. Caller must free(*out_buf) when *out_buf != NULL. */
bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out_buf, size_t *out_len,
                    WebpatchStats *stats);

/* Transitions UNPATCHED -> PATCHED once per Steam Helper start. Returns true on the transition. */
bool webpatch_state_mark_patched(WebpatchState *state);

#endif
