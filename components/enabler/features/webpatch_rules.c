#include "features/webpatch_rules.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    WEBPATCH_INITIAL_SPAN_CAP = 32,
    /* Length of the shortest gate, "(0,a.b)()". */
    WEBPATCH_MIN_GATE_LEN = sizeof("(0,a.b)()") - 1,
};

int webpatch_target_file(const char *path, const AnchorDB *db) {
    if (!path || !strstr(path, "/steamui/")) return -1;
    const char *name = strrchr(path, '/') + 1;
    for (size_t i = 0; i < db->webpatch_file_count; i++) {
        if (strcmp(name, db->webpatch_files[i]) == 0) return (int)i;
    }
    return -1;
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
    while (i > 0 && is_ident_char(buf[i - 1]))
        i--;
    if (i == fn_end || i == 0 || buf[i - 1] != '.') return SIZE_MAX;
    i--; /* skip '.' */

    size_t mod_end = i;
    while (i > 0 && is_ident_char(buf[i - 1]))
        i--;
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

/* Adds the span of the gate before each occurrence of anchor. Returns false when memory ran out. */
static bool collect_spans(const char *input, size_t input_len, const char *anchor, size_t gate_scan_back,
                          SpanList *spans, size_t *added) {
    size_t alen = strlen(anchor);
    size_t search_from = 0;
    while (search_from + alen <= input_len) {
        const char *hit = memmem(input + search_from, input_len - search_from, anchor, alen);
        if (!hit) break;
        size_t hit_pos = (size_t)(hit - input);
        size_t window_start = hit_pos > gate_scan_back ? hit_pos - gate_scan_back : 0;

        for (size_t pos = hit_pos; pos >= window_start + WEBPATCH_MIN_GATE_LEN; pos--) {
            size_t gstart = match_platform_gate_before(input, pos);
            if (gstart != SIZE_MAX) {
                if (!span_list_push(spans, gstart, pos)) return false;
                (*added)++;
                break;
            }
        }
        search_from = hit_pos + alen;
    }
    return true;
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

static char *build_patched_output(const char *input, size_t input_len, const PatchSpan *spans, size_t unique,
                                  const char *replacement, size_t *out_len) {
    const size_t rep_len = strlen(replacement);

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
        memcpy(out + out_pos, replacement, rep_len);
        out_pos += rep_len;
        in_pos = spans[i].end;
    }
    if (in_pos < input_len) {
        memcpy(out + out_pos, input + in_pos, input_len - in_pos);
        out_pos += input_len - in_pos;
    }
    out[out_pos] = '\0';
    *out_len = out_pos;
    return out;
}

static bool collect_all_anchors(const char *input, size_t input_len, const AnchorDB *db, SpanList *spans,
                                uint32_t *anchors_patched) {
    for (size_t a = 0; a < db->webpatch_anchor_count; a++) {
        size_t added = 0;
        if (!collect_spans(input, input_len, db->webpatch_anchors[a], db->webpatch_gate_scan_back, spans, &added)) {
            return false;
        }
        if (added > 0) *anchors_patched |= (uint32_t)1U << a;
    }
    return true;
}

bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out, size_t *out_len,
                    uint32_t *anchors_patched) {
    *out = NULL;
    *out_len = 0;
    *anchors_patched = 0;
    if (!db->validated) return true;

    SpanList spans = {0};
    bool ok = collect_all_anchors(input, input_len, db, &spans, anchors_patched);
    if (ok && spans.count > 0) {
        size_t unique = dedup_sorted_spans(spans.items, spans.count);
        *out = build_patched_output(input, input_len, spans.items, unique, db->webpatch_replacement, out_len);
        ok = *out != NULL;
    }
    free(spans.items);
    if (!ok) *anchors_patched = 0;
    return ok;
}

void webpatch_tracker_init(WebpatchTracker *t, const AnchorDB *db) {
    *t = (WebpatchTracker){
        .outcome = WEBPATCH_PENDING,
        .required_anchors = ((uint32_t)1U << db->webpatch_anchor_count) - 1U,
        .listed_files = ((uint32_t)1U << db->webpatch_file_count) - 1U,
    };
}

WebpatchOutcome webpatch_tracker_on_file(WebpatchTracker *t, int file_index, uint32_t anchors_patched) {
    if (t->outcome != WEBPATCH_PENDING || file_index < 0) return WEBPATCH_PENDING;
    t->patched_anchors |= anchors_patched;
    t->opened_files |= (uint32_t)1U << file_index;
    if ((t->patched_anchors & t->required_anchors) == t->required_anchors) {
        t->outcome = WEBPATCH_OK;
    } else if ((t->opened_files & t->listed_files) == t->listed_files) {
        t->outcome = WEBPATCH_FAILED;
    }
    return t->outcome;
}
