#include "features/webpatch_rules.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    WEBPATCH_DEFAULT_GATE_SCAN_BACK = 160,
    WEBPATCH_INITIAL_SPAN_CAP = 32,
    WEBPATCH_MIN_GATE_LEN = 10,
};

bool webpatch_is_target_js_path(const char *path) {
    if (!path) return false;
    if (!strstr(path, "/steamui/")) return false;
    size_t len = strlen(path);
    return len >= 3 && strcmp(path + len - 3, ".js") == 0;
}

bool webpatch_extract_steamui_dir(const char *path, char *out_dir, size_t out_size) {
    if (!path || !out_dir || out_size == 0) return false;
    const char *marker = "/steamui/";
    const char *hit = strstr(path, marker);
    if (!hit) return false;
    size_t dir_len = (size_t)(hit - path) + strlen("/steamui");
    if (dir_len == 0 || dir_len >= out_size) return false;
    memcpy(out_dir, path, dir_len);
    out_dir[dir_len] = '\0';
    return true;
}

static bool is_ident_char(char c) {
    return isalnum((unsigned char)c) || c == '_' || c == '$';
}

/* Matches `(0,<mod>.<fn>)()` ending at `end_idx` (exclusive). Returns start index or SIZE_MAX. */
static size_t match_platform_gate_before(const char *buf, size_t end_idx) {
    if (end_idx < WEBPATCH_MIN_GATE_LEN) return SIZE_MAX;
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

typedef struct {
    PatchSpan *items;
    size_t count;
    size_t cap;
} SpanList;

static bool span_list_push(SpanList *list, size_t start, size_t end) {
    if (list->count >= list->cap) {
        size_t next_cap = list->cap == 0 ? WEBPATCH_INITIAL_SPAN_CAP : list->cap * 2;
        PatchSpan *grown = (PatchSpan *)realloc(list->items, next_cap * sizeof(PatchSpan));
        if (!grown) return false;
        list->items = grown;
        list->cap = next_cap;
    }
    list->items[list->count].start = start;
    list->items[list->count].end = end;
    list->count++;
    return true;
}

static int compare_spans(const void *a, const void *b) {
    const PatchSpan *sa = (const PatchSpan *)a;
    const PatchSpan *sb = (const PatchSpan *)b;
    if (sa->start < sb->start) return -1;
    if (sa->start > sb->start) return 1;
    return 0;
}

static const char *const k_default_webpatch_anchors[] = {
    "#AppProperties_CompatibilityPage",
    "#Settings_Page_Compatibility",
    "#Settings_SteamPlay_SteamPlay",
};

static size_t collect_spans(const char *input, size_t input_len, const char *anchor, size_t gate_scan_back,
                            SpanList *spans, bool *out_matched, bool *out_oom) {
    size_t alen = strlen(anchor);
    if (alen == 0) return 0;

    size_t added = 0;
    size_t search_from = 0;
    while (search_from + alen <= input_len) {
        const char *hit = memmem(input + search_from, input_len - search_from, anchor, alen);
        if (!hit) break;
        *out_matched = true;
        size_t hit_pos = (size_t)(hit - input);
        size_t window_start = hit_pos > gate_scan_back ? hit_pos - gate_scan_back : 0;

        for (size_t pos = hit_pos; pos >= window_start + WEBPATCH_MIN_GATE_LEN; pos--) {
            size_t gstart = match_platform_gate_before(input, pos);
            if (gstart != SIZE_MAX) {
                if (!span_list_push(spans, gstart, pos)) {
                    *out_oom = true;
                    return added;
                }
                added++;
                break;
            }
        }
        search_from = hit_pos + alen;
    }
    return added;
}

static size_t dedup_sorted_spans(PatchSpan *spans, size_t span_count) {
    qsort(spans, span_count, sizeof(PatchSpan), compare_spans);
    size_t unique = 0;
    for (size_t i = 0; i < span_count; i++) {
        if (unique > 0 && spans[i].start < spans[unique - 1].end) continue;
        spans[unique++] = spans[i];
    }
    return unique;
}

static char *build_patched_output(const char *input, size_t input_len, const PatchSpan *spans,
                                  size_t unique, size_t *out_len) {
    static const char k_rep[] = "(!0)";
    const size_t rep_len = sizeof(k_rep) - 1;

    size_t total = input_len;
    for (size_t i = 0; i < unique; i++) {
        total = total - (spans[i].end - spans[i].start) + rep_len;
    }

    char *out = (char *)malloc(total + 1);
    if (!out) return NULL;

    size_t in_pos = 0;
    size_t out_pos = 0;
    for (size_t i = 0; i < unique; i++) {
        size_t copy_len = spans[i].start - in_pos;
        if (copy_len > 0) {
            memcpy(out + out_pos, input + in_pos, copy_len);
            out_pos += copy_len;
        }
        memcpy(out + out_pos, k_rep, rep_len);
        out_pos += rep_len;
        in_pos = spans[i].end;
    }
    if (in_pos < input_len) {
        memcpy(out + out_pos, input + in_pos, input_len - in_pos);
        out_pos += input_len - in_pos;
    }
    out[out_pos] = '\0';
    if (out_len) *out_len = out_pos;
    return out;
}

size_t webpatch_required_anchor_count(const AnchorDB *db) {
    if (db && db->webpatch_anchor_count > 0) return db->webpatch_anchor_count;
    return sizeof(k_default_webpatch_anchors) / sizeof(k_default_webpatch_anchors[0]);
}

static bool collect_all_anchors(const char *input, size_t input_len, const AnchorDB *db,
                                size_t anchor_count, size_t gate_scan_back, SpanList *spans,
                                WebpatchStats *acc) {
    bool oom = false;
    for (size_t a = 0; a < anchor_count && !oom; a++) {
        const char *anchor = (db && db->webpatch_anchor_count > 0)
            ? db->webpatch_anchors[a]
            : k_default_webpatch_anchors[a];
        bool anchor_found = false;
        size_t added = collect_spans(input, input_len, anchor, gate_scan_back, spans, &anchor_found, &oom);
        if (anchor_found) {
            acc->anchors_matched++;
            acc->anchors_found_mask |= ((uint32_t)1U << a);
        }
        if (added > 0) acc->anchors_patched_mask |= ((uint32_t)1U << a);
    }
    return !oom;
}

bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out_buf, size_t *out_len,
                    WebpatchStats *stats) {
    if (out_buf) *out_buf = NULL;
    if (out_len) *out_len = 0;
    if (stats) memset(stats, 0, sizeof(*stats));
    if (!input || input_len == 0) return false;

    size_t anchor_count = webpatch_required_anchor_count(db);
    if (anchor_count == 0 || anchor_count > WEBPATCH_ANCHOR_MAX) return false;
    size_t gate_scan_back = (db && db->webpatch_gate_scan_back > 0)
        ? db->webpatch_gate_scan_back
        : WEBPATCH_DEFAULT_GATE_SCAN_BACK;

    SpanList spans = {0};
    WebpatchStats acc = {0};
    if (!collect_all_anchors(input, input_len, db, anchor_count, gate_scan_back, &spans, &acc)) {
        free(spans.items);
        return false;
    }
    if (spans.count == 0) {
        if (stats) {
            stats->anchors_matched = acc.anchors_matched;
            stats->anchors_found_mask = acc.anchors_found_mask;
        }
        free(spans.items);
        return false;
    }

    size_t unique = dedup_sorted_spans(spans.items, spans.count);
    if (out_buf) {
        size_t result_len = 0;
        char *out = build_patched_output(input, input_len, spans.items, unique, &result_len);
        free(spans.items);
        if (!out) return false;
        *out_buf = out;
        if (out_len) *out_len = result_len;
    } else {
        free(spans.items);
    }

    if (stats) {
        acc.patches_applied = unique;
        *stats = acc;
    }
    return true;
}

bool webpatch_tracker_init(WebpatchTracker *t, size_t anchor_count) {
    if (!t || anchor_count == 0 || anchor_count > WEBPATCH_ANCHOR_MAX) return false;
    t->outcome = WEBPATCH_OUTCOME_PENDING;
    t->patched_mask = 0;
    t->required_mask = ((uint32_t)1U << anchor_count) - 1U;
    return true;
}

bool webpatch_tracker_on_file_patched(WebpatchTracker *t, uint32_t anchors_patched_mask) {
    if (!t || t->outcome != WEBPATCH_OUTCOME_PENDING) return false;
    t->patched_mask |= anchors_patched_mask;
    if ((t->patched_mask & t->required_mask) == t->required_mask) {
        t->outcome = WEBPATCH_OUTCOME_OK;
        return true;
    }
    return false;
}

bool webpatch_tracker_on_verify_complete(WebpatchTracker *t, uint32_t disk_patchable_mask, bool scan_complete) {
    if (!t || t->outcome != WEBPATCH_OUTCOME_PENDING || !scan_complete) return false;
    if (((t->patched_mask | disk_patchable_mask) & t->required_mask) != t->required_mask) {
        t->outcome = WEBPATCH_OUTCOME_FAILED;
        return true;
    }
    return false;
}
