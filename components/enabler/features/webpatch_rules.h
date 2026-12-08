#ifndef GLUON_WEBPATCH_RULES_H
#define GLUON_WEBPATCH_RULES_H

#include "locator/anchor_db.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

_Static_assert(WEBPATCH_ANCHOR_MAX < 32 && WEBPATCH_FILE_MAX < 32, "webpatch keeps one bit per anchor and file");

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

/* Replaces the platform gate before each anchor in input with db->webpatch_replacement. db comes from a validated
 * anchor file, so every anchor is a non-empty string (feat_webpatch refuses to run otherwise).
 * *anchors_patched gets one bit per anchor (index into db->webpatch_anchors) that had a gate replaced; when it is not
 * zero, *out holds the patched text of *out_len bytes for the caller to free. Returns false only when memory ran out,
 * which says nothing about the anchors. */
bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out, size_t *out_len,
                    uint32_t *anchors_patched);

void webpatch_tracker_init(WebpatchTracker *t, const AnchorDB *db);
/* Records that the listed file file_index (from webpatch_target_file) was opened and which anchors it patched. Returns
 * the new outcome when this call decided it, WEBPATCH_PENDING otherwise. */
WebpatchOutcome webpatch_tracker_on_file(WebpatchTracker *t, int file_index, uint32_t anchors_patched);

#endif
