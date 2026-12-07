#ifndef GLUON_WEBPATCH_RULES_H
#define GLUON_WEBPATCH_RULES_H

#include "locator/anchor_db.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

_Static_assert(WEBPATCH_ANCHOR_MAX <= 32 && WEBPATCH_FILE_MAX <= 32, "webpatch masks are 32-bit");

typedef struct {
    size_t anchors_matched;
    size_t patches_applied;
    uint32_t anchors_found_mask;
    uint32_t anchors_patched_mask;
} WebpatchStats;

typedef enum {
    WEBPATCH_PENDING = 0,
    WEBPATCH_OK,
    WEBPATCH_FAILED,
} WebpatchOutcome;

/* What webpatch has established in this process: OK once every anchor was patched, FAILED once every file the
 * anchor file names was opened without that happening, PENDING until one of the two. */
typedef struct {
    WebpatchOutcome outcome;
    uint32_t required_anchors;
    uint32_t patched_anchors;
    uint32_t listed_files;
    uint32_t opened_files;
} WebpatchTracker;

/* Index into db->webpatch_files of the steamui script at path, or -1 when path is not one of them. */
int webpatch_target_file(const char *path, const AnchorDB *db);

/* Replaces the platform gate before each anchor in input with db->webpatch_replacement. Returns true when at least
 * one gate was replaced; *out_buf (when out_buf is not NULL) then holds the patched text for the caller to free. */
bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out_buf, size_t *out_len,
                    WebpatchStats *stats);

void webpatch_tracker_init(WebpatchTracker *t, const AnchorDB *db);
/* Records that listed file file_index was opened and which anchors it patched. Returns the new outcome when this
 * call decided it, WEBPATCH_PENDING otherwise. */
WebpatchOutcome webpatch_tracker_on_file(WebpatchTracker *t, int file_index, uint32_t anchors_patched);

#endif
