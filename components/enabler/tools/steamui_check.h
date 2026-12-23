#ifndef GLUON_STEAMUI_CHECK_H
#define GLUON_STEAMUI_CHECK_H

#include "locator/anchor_db.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* What the webpatch rules (features/webpatch_rules.h) find in the UI scripts of a Steam build read from disk. */
typedef struct {
    size_t scripts;   /* the scripts read */
    uint32_t seen;    /* one bit per anchor of db->webpatch_anchors that some script holds */
    uint32_t patched; /* one bit per anchor some script holds behind a gate */
} SteamuiCheck;

/* Reads every script under steamui_dir, at any depth, that the enabler would patch (webpatch_is_steamui_script, so the
 * directory's name is `steamui`) and applies the rules to it. Returns false, with *out partial, when a directory or a
 * script cannot be read or memory runs out. */
bool steamui_check_dir(const char *steamui_dir, const AnchorDB *db, SteamuiCheck *out);

/* Whether every anchor of db is patched in some script, the condition for the enabler's `ok`. */
bool steamui_check_passed(const SteamuiCheck *check, const AnchorDB *db);

#endif
