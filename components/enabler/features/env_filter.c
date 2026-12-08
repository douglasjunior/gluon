#include "features/env_filter.h"

#include "core/enabler_process.h"

#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

static bool is_enabler_entry(const char *entry, size_t len, const char *enabler_name) {
    if (!enabler_name || enabler_name[0] == '\0' || len == 0) return false;
    size_t elen = strlen(enabler_name);
    if (len == elen && strncmp(entry, enabler_name, len) == 0) return true;
    /* Match `/libgluon_enabler.dylib` at the end of a full path. */
    if (len > elen && entry[len - elen - 1] == '/' && strncmp(entry + (len - elen), enabler_name, elen) == 0) {
        return true;
    }
    return false;
}

/* Length of "NAME=" when entry sets a variable that loads libraries into the child, else 0. */
static size_t insert_var_name_len(const char *entry) {
    static const char *const k_vars[] = {"DYLD_INSERT_LIBRARIES=", "STEAM_DYLD_INSERT_LIBRARIES="};
    for (size_t i = 0; i < sizeof(k_vars) / sizeof(k_vars[0]); i++) {
        size_t len = strlen(k_vars[i]);
        if (strncmp(entry, k_vars[i], len) == 0) return len;
    }
    return 0;
}

/* Rewrites a "NAME=path:path" entry without the enabler's paths. Returns false when it has none (or memory ran out),
 * and the caller keeps the entry. Otherwise *out is the new entry, or NULL when no path is left and the variable is
 * dropped. */
static bool drop_enabler_paths(const char *entry, size_t name_len, const char *enabler_name, char **out) {
    *out = NULL;
    char *kv = (char *)malloc(strlen(entry) + 1);
    if (!kv) return false;
    memcpy(kv, entry, name_len);
    size_t n = name_len;
    bool changed = false;
    for (const char *p = entry + name_len; *p != '\0';) {
        const char *colon = strchr(p, ':');
        size_t len = colon ? (size_t)(colon - p) : strlen(p);
        if (is_enabler_entry(p, len, enabler_name)) {
            changed = true;
        } else if (len > 0) {
            if (n > name_len) kv[n++] = ':';
            memcpy(kv + n, p, len);
            n += len;
        }
        if (!colon) break;
        p = colon + 1;
    }
    kv[n] = '\0';
    if (!changed || n == name_len) {
        free(kv);
        return changed;
    }
    *out = kv;
    return true;
}

char **env_filter_build(const char *path, char *const envp[], const char *enabler_name) {
    if (!envp || steam_path_is_client(path)) return NULL;

    size_t count = 0;
    while (envp[count] != NULL) count++;
    char **out = (char **)calloc(count + 1, sizeof(char *));
    if (!out) return NULL;

    bool changed = false;
    size_t n = 0;
    for (size_t i = 0; i < count; i++) {
        size_t name_len = insert_var_name_len(envp[i]);
        char *kv = NULL;
        if (name_len > 0 && drop_enabler_paths(envp[i], name_len, enabler_name, &kv)) {
            changed = true;
            if (kv) out[n++] = kv;
            continue;
        }
        out[n] = strdup(envp[i]);
        if (!out[n]) {
            env_filter_free(out);
            return NULL;
        }
        n++;
    }
    if (!changed) {
        env_filter_free(out);
        return NULL;
    }
    return out;
}

void env_filter_free(char **envp) {
    if (!envp) return;
    for (size_t i = 0; envp[i] != NULL; i++) {
        free(envp[i]);
    }
    free(envp);
}
