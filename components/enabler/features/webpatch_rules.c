#include "features/webpatch_rules.h"

#include "core/enabler_io.h"

#include <ctype.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

enum {
    WEBPATCH_DEFAULT_GATE_SCAN_BACK = 160,
    WEBPATCH_MAX_SPANS = 32,
    WEBPATCH_MIN_GATE_LEN = 10,
    WEBPATCH_MAX_SCAN_BYTES = 64 * 1024 * 1024,
    WEBPATCH_DIR_MAX_DEPTH = 4,
};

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
                            PatchSpan *spans, size_t max_spans, bool *out_matched) {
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
                if (added < max_spans) {
                    spans[added].start = gstart;
                    spans[added].end = pos;
                    added++;
                }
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

bool webpatch_apply(const char *input, size_t input_len, const AnchorDB *db, char **out_buf, size_t *out_len,
                    WebpatchStats *stats) {
    if (out_buf) *out_buf = NULL;
    if (out_len) *out_len = 0;
    if (stats) {
        stats->anchors_matched = 0;
        stats->patches_applied = 0;
    }
    if (!input || input_len == 0) return false;

    size_t anchor_count = (db && db->webpatch_anchor_count > 0)
        ? db->webpatch_anchor_count
        : sizeof(k_default_webpatch_anchors) / sizeof(k_default_webpatch_anchors[0]);
    size_t gate_scan_back = (db && db->webpatch_gate_scan_back > 0)
        ? db->webpatch_gate_scan_back
        : WEBPATCH_DEFAULT_GATE_SCAN_BACK;

    PatchSpan spans[WEBPATCH_MAX_SPANS];
    size_t span_count = 0;
    size_t matched = 0;

    for (size_t a = 0; a < anchor_count; a++) {
        const char *anchor = (db && db->webpatch_anchor_count > 0)
            ? db->webpatch_anchors[a]
            : k_default_webpatch_anchors[a];
        bool anchor_found = false;
        span_count += collect_spans(input, input_len, anchor, gate_scan_back,
                                    spans + span_count, WEBPATCH_MAX_SPANS - span_count, &anchor_found);
        if (anchor_found) matched++;
    }

    if (stats) stats->anchors_matched = matched;
    if (span_count == 0) return false;

    size_t unique = dedup_sorted_spans(spans, span_count);
    size_t result_len = 0;
    char *out = build_patched_output(input, input_len, spans, unique, &result_len);
    if (!out) return false;

    if (out_buf) *out_buf = out;
    else free(out);
    if (out_len) *out_len = result_len;
    if (stats) stats->patches_applied = unique;
    return true;
}

WebpatchReport webpatch_state_on_result(WebpatchState *state, bool patched, bool is_sp_js, bool any_sibling_matches) {
    if (!state || *state != WEBPATCH_STATE_PENDING) {
        return WEBPATCH_REPORT_NONE;
    }
    if (patched) {
        *state = WEBPATCH_STATE_OK;
        return WEBPATCH_REPORT_OK;
    }
    if (is_sp_js && !any_sibling_matches) {
        *state = WEBPATCH_STATE_FAILED;
        return WEBPATCH_REPORT_FAILED;
    }
    return WEBPATCH_REPORT_NONE;
}

static bool has_js_extension(const char *name) {
    size_t len = strlen(name);
    return len >= 3 && strcmp(name + len - 3, ".js") == 0;
}

static bool scan_dir_for_match(const char *dir_path, const char *skip_basename, const AnchorDB *db,
                               int (*open_fn)(const char *, int, ...), int depth) {
    if (!dir_path || !open_fn || depth > WEBPATCH_DIR_MAX_DEPTH) return false;
    DIR *dir = opendir(dir_path);
    if (!dir) return false;

    bool found = false;
    struct dirent *ent = NULL;
    while (!found && (ent = readdir(dir)) != NULL) {
        const char *name = ent->d_name;
        if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) continue;

        char child[1024];
        int n = snprintf(child, sizeof(child), "%s/%s", dir_path, name);
        if (n <= 0 || (size_t)n >= sizeof(child)) continue;

        struct stat st;
        if (stat(child, &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) {
            found = scan_dir_for_match(child, NULL, db, open_fn, depth + 1);
            continue;
        }
        if (!S_ISREG(st.st_mode) || !has_js_extension(name)) continue;
        if (skip_basename && strcmp(name, skip_basename) == 0) continue;

        int fd = open_fn(child, O_RDONLY | O_CLOEXEC, 0);
        if (fd < 0) continue;
        size_t total = 0;
        char *buf = enabler_read_fd_bounded(fd, WEBPATCH_MAX_SCAN_BYTES, &total);
        close(fd);
        if (!buf) continue;
        found = webpatch_apply(buf, total, db, NULL, NULL, NULL);
        free(buf);
    }
    closedir(dir);
    return found;
}

bool webpatch_dir_has_match(const char *steamui_dir, const char *skip_basename, const AnchorDB *db,
                            int (*open_fn)(const char *, int, ...)) {
    return scan_dir_for_match(steamui_dir, skip_basename, db, open_fn, 0);
}
