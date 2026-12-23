#include "tools/steamui_check.h"

#include "core/enabler_io.h"
#include "features/webpatch_rules.h"

#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

static bool check_script(const char *path, const AnchorDB *db, SteamuiCheck *out) {
    size_t len = 0;
    char *text = enabler_read_file_bounded(path, WEBPATCH_MAX_JS_BYTES, &len);
    if (!text) return false;
    char *patched_text = NULL;
    size_t patched_len = 0;
    uint32_t seen = 0, patched = 0;
    bool applied = webpatch_apply(text, len, db, &patched_text, &patched_len, &seen, &patched);
    free(patched_text);
    free(text);
    if (!applied) return false;
    out->scripts++;
    out->seen |= seen;
    out->patched |= patched;
    return true;
}

static bool walk(const char *dir, const AnchorDB *db, SteamuiCheck *out) {
    DIR *handle = opendir(dir);
    if (!handle) return false;
    bool ok = true;
    const struct dirent *entry;
    while (ok && (entry = readdir(handle)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
        char path[1024];
        struct stat st;
        int n = snprintf(path, sizeof(path), "%s/%s", dir, entry->d_name);
        if (n < 0 || (size_t)n >= sizeof(path) || lstat(path, &st) != 0) {
            ok = false;
        } else if (S_ISDIR(st.st_mode)) {
            ok = walk(path, db, out);
        } else if (S_ISREG(st.st_mode) && st.st_size > 0 && webpatch_is_steamui_script(path)) {
            ok = check_script(path, db, out);
        }
    }
    closedir(handle);
    return ok;
}

bool steamui_check_dir(const char *steamui_dir, const AnchorDB *db, SteamuiCheck *out) {
    *out = (SteamuiCheck){0};
    return walk(steamui_dir, db, out);
}

bool steamui_check_passed(const SteamuiCheck *check, const AnchorDB *db) {
    WebpatchTracker tracker;
    webpatch_tracker_init(&tracker, db);
    return webpatch_tracker_on_script(&tracker, check->seen, check->patched) == WEBPATCH_OK;
}
