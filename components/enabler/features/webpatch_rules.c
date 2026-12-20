#include "features/webpatch_rules.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    WEBPATCH_INITIAL_SPAN_CAP = 32,
    /* Length of the shortest gate, "a()". */
    WEBPATCH_MIN_GATE_LEN = sizeof("a()") - 1,
    /* Length of the shortest module-qualified gate, "(0,a.b)()". */
    WEBPATCH_MIN_QUALIFIED_GATE_LEN = sizeof("(0,a.b)()") - 1,
};

bool webpatch_is_steamui_script(const char *path) {
    static const char k_ext[] = ".js";
    if (!path || !strstr(path, "/steamui/")) return false;
    size_t len = strlen(path);
    return len >= sizeof(k_ext) - 1 && strcmp(path + len - (sizeof(k_ext) - 1), k_ext) == 0;
}

static bool is_ident_char(char c) {
    return isalnum((unsigned char)c) || c == '_' || c == '$';
}

/* Matches `(0,<mod>.<fn>)()` ending at `end_idx` (exclusive). Returns start index or SIZE_MAX. */
static size_t match_platform_gate_before(const char *buf, size_t end_idx) {
    if (end_idx < WEBPATCH_MIN_QUALIFIED_GATE_LEN) return SIZE_MAX;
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

/* The bodies of the `import{...}from"..."` clauses of one script, found on first use. */
typedef struct {
    SpanList bodies;
    bool collected;
} ImportClauses;

static bool is_space(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

static size_t skip_spaces(const char *buf, size_t pos, size_t len) {
    while (pos < len && is_space(buf[pos])) pos++;
    return pos;
}

static size_t skip_identifier(const char *buf, size_t pos, size_t len) {
    while (pos < len && is_ident_char(buf[pos])) pos++;
    return pos;
}

/* Adds the body of the import clause whose keyword starts at `kw` (`import{a,b as c}from`, optionally with a default
 * binding before the braces) when one starts there. Returns false when memory ran out. */
static bool add_import_clause(ImportClauses *clauses, const char *buf, size_t len, size_t kw) {
    static const char k_import[] = "import";
    static const char k_from[] = "from";
    if (kw > 0 && (is_ident_char(buf[kw - 1]) || buf[kw - 1] == '.')) return true;
    size_t pos = skip_spaces(buf, kw + sizeof(k_import) - 1, len);
    size_t name_end = skip_identifier(buf, pos, len);
    if (name_end > pos) { /* a default binding: `import d,{...}` */
        pos = skip_spaces(buf, name_end, len);
        if (pos >= len || buf[pos] != ',') return true;
        pos = skip_spaces(buf, pos + 1, len);
    }
    if (pos >= len || buf[pos] != '{') return true;
    size_t body = pos + 1;
    const char *close = memchr(buf + body, '}', len - body);
    if (!close) return true;
    size_t body_end = (size_t)(close - buf);
    pos = skip_spaces(buf, body_end + 1, len);
    if (pos + sizeof(k_from) - 1 > len || memcmp(buf + pos, k_from, sizeof(k_from) - 1) != 0) return true;
    return span_list_push(&clauses->bodies, body, body_end);
}

static bool collect_import_clauses(ImportClauses *clauses, const char *buf, size_t len) {
    static const char k_import[] = "import";
    clauses->collected = true;
    size_t from = 0;
    while (from + sizeof(k_import) - 1 <= len) {
        const char *hit = memmem(buf + from, len - from, k_import, sizeof(k_import) - 1);
        if (!hit) break;
        size_t kw = (size_t)(hit - buf);
        if (!add_import_clause(clauses, buf, len, kw)) return false;
        from = kw + sizeof(k_import) - 1;
    }
    return true;
}

/* Whether the entry buf[start, end) of an import clause, `name` or `name as local`, binds `fn`. */
static bool import_entry_binds(const char *buf, size_t start, size_t end, const char *fn, size_t fn_len) {
    size_t pos = skip_spaces(buf, start, end);
    size_t bound_start = pos;
    size_t bound_end = skip_identifier(buf, pos, end);
    pos = skip_spaces(buf, bound_end, end);
    if (pos < end) { /* `name as local` */
        if (pos + 3 > end || buf[pos] != 'a' || buf[pos + 1] != 's' || !is_space(buf[pos + 2])) return false;
        bound_start = skip_spaces(buf, pos + 2, end);
        bound_end = skip_identifier(buf, bound_start, end);
        if (skip_spaces(buf, bound_end, end) != end) return false;
    }
    return bound_end - bound_start == fn_len && memcmp(buf + bound_start, fn, fn_len) == 0;
}

/* Whether some import clause of buf binds the local name buf[fn_start, fn_end). */
static bool is_imported_name(ImportClauses *clauses, const char *buf, size_t len, size_t fn_start, size_t fn_end,
                             bool *oom) {
    if (!clauses->collected && !collect_import_clauses(clauses, buf, len)) {
        *oom = true;
        return false;
    }
    for (size_t c = 0; c < clauses->bodies.count; c++) {
        size_t entry = clauses->bodies.items[c].start;
        const size_t body_end = clauses->bodies.items[c].end;
        while (entry <= body_end) {
            const char *comma = memchr(buf + entry, ',', body_end - entry);
            size_t entry_end = comma ? (size_t)(comma - buf) : body_end;
            if (import_entry_binds(buf, entry, entry_end, buf + fn_start, fn_end - fn_start)) return true;
            entry = entry_end + 1;
        }
    }
    return false;
}

/* Matches `<fn>()` ending at `end_idx` (exclusive) where <fn> is a bare identifier an import clause of buf binds, the
 * way a bundle of ES modules calls an imported function. Returns start index or SIZE_MAX. */
static size_t match_imported_gate_before(const char *buf, size_t len, size_t end_idx, ImportClauses *clauses,
                                         bool *oom) {
    if (end_idx < WEBPATCH_MIN_GATE_LEN || buf[end_idx - 2] != '(' || buf[end_idx - 1] != ')') return SIZE_MAX;
    size_t fn_end = end_idx - 2;
    size_t i = fn_end;
    while (i > 0 && is_ident_char(buf[i - 1])) i--;
    if (i == fn_end || isdigit((unsigned char)buf[i])) return SIZE_MAX;
    if (i > 0 && buf[i - 1] == '.') return SIZE_MAX; /* a method call */
    return is_imported_name(clauses, buf, len, i, fn_end, oom) ? i : SIZE_MAX;
}

static int compare_spans(const void *a, const void *b) {
    const PatchSpan *sa = (const PatchSpan *)a;
    const PatchSpan *sb = (const PatchSpan *)b;
    if (sa->start < sb->start) return -1;
    if (sa->start > sb->start) return 1;
    return 0;
}

/* Adds the span of the gate before each occurrence of anchor. *occurrences counts the occurrences, *added those with a
 * gate. Returns false when memory ran out. */
static bool collect_spans(const char *input, size_t input_len, const char *anchor, size_t gate_scan_back,
                          ImportClauses *clauses, SpanList *spans, size_t *occurrences, size_t *added) {
    size_t alen = strlen(anchor);
    size_t search_from = 0;
    while (search_from + alen <= input_len) {
        const char *hit = memmem(input + search_from, input_len - search_from, anchor, alen);
        if (!hit) break;
        (*occurrences)++;
        size_t hit_pos = (size_t)(hit - input);
        size_t window_start = hit_pos > gate_scan_back ? hit_pos - gate_scan_back : 0;

        for (size_t pos = hit_pos; pos >= window_start + WEBPATCH_MIN_GATE_LEN; pos--) {
            bool oom = false;
            size_t gstart = match_platform_gate_before(input, pos);
            if (gstart == SIZE_MAX) gstart = match_imported_gate_before(input, input_len, pos, clauses, &oom);
            if (oom) return false;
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
                                uint32_t *anchors_seen, uint32_t *anchors_patched) {
    ImportClauses clauses = {0};
    bool ok = true;
    for (size_t a = 0; ok && a < db->webpatch_anchor_count; a++) {
        size_t occurrences = 0;
        size_t added = 0;
        ok = collect_spans(input, input_len, db->webpatch_anchors[a], db->webpatch_gate_scan_back, &clauses, spans,
                           &occurrences, &added);
        if (occurrences > 0) *anchors_seen |= (uint32_t)1U << a;
        if (added > 0) *anchors_patched |= (uint32_t)1U << a;
    }
    free(clauses.bodies.items);
    return ok;
}

bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out, size_t *out_len,
                    uint32_t *anchors_seen, uint32_t *anchors_patched) {
    *out = NULL;
    *out_len = 0;
    *anchors_seen = 0;
    *anchors_patched = 0;

    SpanList spans = {0};
    bool ok = collect_all_anchors(input, input_len, db, &spans, anchors_seen, anchors_patched);
    if (ok && spans.count > 0) {
        size_t unique = dedup_sorted_spans(spans.items, spans.count);
        *out = build_patched_output(input, input_len, spans.items, unique, db->webpatch_replacement, out_len);
        ok = *out != NULL;
    }
    free(spans.items);
    if (!ok) {
        *anchors_seen = 0;
        *anchors_patched = 0;
    }
    return ok;
}

void webpatch_tracker_init(WebpatchTracker *t, const AnchorDB *db) {
    *t = (WebpatchTracker){
        .outcome = WEBPATCH_PENDING,
        .required_anchors = ((uint32_t)1U << db->webpatch_anchor_count) - 1U,
    };
}

WebpatchOutcome webpatch_tracker_on_script(WebpatchTracker *t, uint32_t anchors_seen, uint32_t anchors_patched) {
    if (t->outcome == WEBPATCH_OK) return WEBPATCH_PENDING;
    t->patched_anchors |= anchors_patched;
    /* Steam opens its scripts in any order, so a script that patches an anchor may come after one that only names it:
     * an anchor fails only while no script has patched it, and a later OK replaces a FAILED. */
    const uint32_t ungated = anchors_seen & ~t->patched_anchors;
    if ((t->patched_anchors & t->required_anchors) == t->required_anchors) {
        t->outcome = WEBPATCH_OK;
        return WEBPATCH_OK;
    }
    if (t->outcome == WEBPATCH_PENDING && ungated != 0) {
        t->outcome = WEBPATCH_FAILED;
        t->ungated_anchors = ungated;
        return WEBPATCH_FAILED;
    }
    return WEBPATCH_PENDING;
}
