#include "features/env_filter.h"

#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *path_basename(const char *path) {
    if (!path) return "";
    const char *slash = strrchr(path, '/');
    return slash ? slash + 1 : path;
}

static bool is_steam_process_path(const char *path) {
    const char *base = path_basename(path);
    return strcmp(base, "steam_osx") == 0 || strcmp(base, "Steam Helper") == 0;
}

static bool is_enabler_entry(const char *entry, size_t len, const char *enabler_name) {
    if (!enabler_name || enabler_name[0] == '\0' || len == 0) return false;
    size_t elen = strlen(enabler_name);
    if (len == elen && strncmp(entry, enabler_name, len) == 0) return true;
    /* Match `/libgluon_enabler.dylib` at the end of a full path. */
    if (len > elen && entry[len - elen - 1] == '/' &&
        strncmp(entry + (len - elen), enabler_name, elen) == 0) {
        return true;
    }
    return false;
}

static bool filter_dyld_value(const char *val, const char *enabler_name, char **out_val) {
    *out_val = NULL;
    if (!val || val[0] == '\0') return false;
    size_t vlen = strlen(val);
    char *out = (char *)malloc(vlen + 1);
    if (!out) return false;
    out[0] = '\0';

    bool changed = false;
    bool first = true;
    const char *p = val;
    while (*p) {
        const char *colon = strchr(p, ':');
        size_t len = colon ? (size_t)(colon - p) : strlen(p);
        if (len > 0) {
            if (is_enabler_entry(p, len, enabler_name)) {
                changed = true;
            } else {
                if (!first) strcat(out, ":");
                strncat(out, p, len);
                first = false;
            }
        }
        if (!colon) break;
        p = colon + 1;
    }

    if (!changed) {
        free(out);
        return false;
    }
    if (out[0] == '\0') {
        free(out);
        *out_val = NULL;
    } else {
        *out_val = out;
    }
    return true;
}

static const char *match_target_var(const char *entry, size_t *out_plen) {
    static const char *const k_vars[] = {
        "DYLD_INSERT_LIBRARIES=",
        "STEAM_DYLD_INSERT_LIBRARIES="
    };
    for (size_t i = 0; i < sizeof(k_vars) / sizeof(k_vars[0]); i++) {
        size_t plen = strlen(k_vars[i]);
        if (strncmp(entry, k_vars[i], plen) == 0) {
            *out_plen = plen;
            return k_vars[i];
        }
    }
    return NULL;
}

char **env_filter_build(const char *path, char *const envp[], const char *enabler_name) {
    if (!envp || is_steam_process_path(path)) return NULL;

    size_t count = 0;
    bool any_changed = false;
    while (envp[count] != NULL) {
        size_t plen = 0;
        if (match_target_var(envp[count], &plen)) {
            char *tmp = NULL;
            if (filter_dyld_value(envp[count] + plen, enabler_name, &tmp)) {
                any_changed = true;
            }
            free(tmp);
        }
        count++;
    }
    if (!any_changed) return NULL;

    char **out = (char **)calloc(count + 1, sizeof(char *));
    if (!out) return NULL;

    size_t out_i = 0;
    for (size_t i = 0; i < count; i++) {
        size_t plen = 0;
        const char *prefix = match_target_var(envp[i], &plen);
        if (prefix) {
            char *filtered_val = NULL;
            if (filter_dyld_value(envp[i] + plen, enabler_name, &filtered_val)) {
                if (filtered_val) {
                    size_t len = plen + strlen(filtered_val) + 1;
                    char *kv = (char *)malloc(len);
                    if (!kv) {
                        free(filtered_val);
                        env_filter_free(out);
                        return NULL;
                    }
                    snprintf(kv, len, "%s%s", prefix, filtered_val);
                    out[out_i++] = kv;
                    free(filtered_val);
                }
                continue;
            }
        }
        out[out_i] = strdup(envp[i]);
        if (!out[out_i]) {
            env_filter_free(out);
            return NULL;
        }
        out_i++;
    }
    out[out_i] = NULL;
    return out;
}

void env_filter_free(char **envp) {
    if (!envp) return;
    for (size_t i = 0; envp[i] != NULL; i++) {
        free(envp[i]);
    }
    free(envp);
}
