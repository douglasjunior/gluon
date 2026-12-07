#include "features/webpatch_rules.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

bool webpatch_is_target_js_path(const char *path) {
    if (!path) return false;
    if (!strstr(path, "/steamui/")) return false;
    size_t len = strlen(path);
    return len >= 3 && strcmp(path + len - 3, ".js") == 0;
}

static bool is_ident_char(char c) {
    return isalnum((unsigned char)c) || c == '_' || c == '$';
}

/* Matches `(0,<mod>.<fn>)()` ending at `end_idx` (exclusive). Returns start index or SIZE_MAX. */
static size_t match_platform_gate_before(const char *buf, size_t end_idx) {
    if (end_idx < 10) return SIZE_MAX;
    if (buf[end_idx - 3] != ')' || buf[end_idx - 2] != '(' || buf[end_idx - 1] != ')') return SIZE_MAX;

    size_t i = end_idx - 3;
    size_t fn_end = i;
    while (i > 0 && is_ident_char(buf[i - 1])) i--;
    if (i == fn_end || i == 0 || buf[i - 1] != '.') return SIZE_MAX;
    i--; /* skip '.' */

    size_t mod_end = i;
    while (i > 0 && is_ident_char(buf[i - 1])) i--;
    if (i == mod_end || i < 3) return SIZE_MAX;

    if (buf[i - 3] == '(' && buf[i - 2] == '0' && buf[i - 1] == ',') {
        return i - 3;
    }
    return SIZE_MAX;
}

typedef struct {
    size_t start;
    size_t end;
} PatchSpan;

static int compare_spans(const void *a, const void *b) {
    const PatchSpan *sa = (const PatchSpan *)a;
    const PatchSpan *sb = (const PatchSpan *)b;
    if (sa->start < sb->start) return -1;
    if (sa->start > sb->start) return 1;
    return 0;
}

bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out_buf, size_t *out_len,
                    WebpatchStats *stats) {
    if (out_buf) *out_buf = NULL;
    if (out_len) *out_len = 0;
    if (stats) {
        stats->anchors_matched = 0;
        stats->patches_applied = 0;
    }
    if (!input || input_len == 0 || !db || db->webpatch_anchor_count == 0) return false;

    PatchSpan spans[32];
    size_t span_count = 0;
    size_t matched = 0;

    for (size_t a = 0; a < db->webpatch_anchor_count; a++) {
        const char *anchor = db->webpatch_anchors[a];
        size_t alen = strlen(anchor);
        if (alen == 0) continue;

        bool anchor_found = false;
        size_t search_from = 0;
        while (search_from + alen <= input_len) {
            const char *hit = memmem(input + search_from, input_len - search_from, anchor, alen);
            if (!hit) break;
            anchor_found = true;
            size_t hit_pos = (size_t)(hit - input);
            size_t window_start = hit_pos > 160 ? hit_pos - 160 : 0;

            /* Search backwards from hit_pos for the nearest `(0,<mod>.<fn>)()` gate. */
            for (size_t pos = hit_pos; pos >= window_start + 10; pos--) {
                size_t gstart = match_platform_gate_before(input, pos);
                if (gstart != SIZE_MAX) {
                    if (span_count < 32) {
                        spans[span_count].start = gstart;
                        spans[span_count].end = pos;
                        span_count++;
                    }
                    break;
                }
            }
            search_from = hit_pos + alen;
        }
        if (anchor_found) matched++;
    }

    if (stats) {
        stats->anchors_matched = matched;
    }
    if (span_count == 0) return false;

    qsort(spans, span_count, sizeof(PatchSpan), compare_spans);

    /* Deduplicate overlapping spans if any. */
    size_t unique = 0;
    for (size_t i = 0; i < span_count; i++) {
        if (unique > 0 && spans[i].start < spans[unique - 1].end) continue;
        spans[unique++] = spans[i];
    }

    const char *rep = "(!0)";
    const size_t rep_len = 4;

    /* Compute output size. */
    size_t total = input_len;
    for (size_t i = 0; i < unique; i++) {
        total = total - (spans[i].end - spans[i].start) + rep_len;
    }

    char *out = (char *)malloc(total + 1);
    if (!out) return false;

    size_t in_pos = 0;
    size_t out_pos = 0;
    for (size_t i = 0; i < unique; i++) {
        size_t copy_len = spans[i].start - in_pos;
        if (copy_len > 0) {
            memcpy(out + out_pos, input + in_pos, copy_len);
            out_pos += copy_len;
        }
        memcpy(out + out_pos, rep, rep_len);
        out_pos += rep_len;
        in_pos = spans[i].end;
    }
    if (in_pos < input_len) {
        memcpy(out + out_pos, input + in_pos, input_len - in_pos);
        out_pos += input_len - in_pos;
    }
    out[out_pos] = '\0';

    if (out_buf) *out_buf = out;
    else free(out);
    if (out_len) *out_len = out_pos;
    if (stats) stats->patches_applied = unique;
    return true;
}
