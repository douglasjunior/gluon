#ifndef GLUON_WEBPATCH_RULES_H
#define GLUON_WEBPATCH_RULES_H

#include "locator/anchor_db.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

_Static_assert(WEBPATCH_ANCHOR_MAX < 32, "webpatch keeps one bit per anchor");

/* Larger than any steamui script; the enabler serves a file beyond it unpatched. */
enum { WEBPATCH_MAX_JS_BYTES = 32 * 1024 * 1024 };

typedef enum {
    WEBPATCH_PENDING = 0,
    WEBPATCH_OK,
    WEBPATCH_FAILED,
} WebpatchOutcome;

/* What webpatch has established in this process: OK once every anchor was patched, FAILED as soon as a script held an
 * anchor without a gate to replace, PENDING until one of the two. */
typedef struct {
    WebpatchOutcome outcome;
    uint32_t required_anchors;
    uint32_t patched_anchors;
    /* When FAILED: the anchors the failing script held without a gate. */
    uint32_t ungated_anchors;
} WebpatchTracker;

/* Whether path is a script of Steam's UI: a `.js` file under a `steamui` directory. Steam names its UI scripts by the
 * hash of their content, so only the text of a script says whether it holds an anchor. */
bool webpatch_is_steamui_script(const char *path);

/* Replaces the platform gate before each anchor in input with db->webpatch_replacement. A gate is a call of an imported
 * function, `(0,<mod>.<fn>)()` or `<fn>()` with <fn> in an import clause of input. db comes from a parsed anchor
 * file, so every anchor is a non-empty string (feat_webpatch refuses to run otherwise).
 * *anchors_seen gets one bit per anchor (index into db->webpatch_anchors) that occurs in input, *anchors_patched one
 * per anchor that had a gate replaced; when *anchors_patched is not zero, *out holds the patched text of *out_len bytes
 * for the caller to free. Returns false only when memory ran out, which says nothing about the anchors. */
bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out, size_t *out_len,
                    uint32_t *anchors_seen, uint32_t *anchors_patched);

void webpatch_tracker_init(WebpatchTracker *t, const AnchorDB *db);
/* Records which anchors one script held and which of them it patched. Returns the new outcome when this call decided
 * it, WEBPATCH_PENDING otherwise: FAILED once a script holds an anchor that no script so far has patched, and OK once
 * every anchor is patched, even after a FAILED. */
WebpatchOutcome webpatch_tracker_on_script(WebpatchTracker *t, uint32_t anchors_seen, uint32_t anchors_patched);

#endif
