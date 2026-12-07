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

static bool has_nonempty_var(char *const envp[], const char *key_eq) {
    size_t klen = strlen(key_eq);
    for (size_t i = 0; envp[i] != NULL; i++) {
        if (strncmp(envp[i], key_eq, klen) == 0 && envp[i][klen] != '\0') {
            return true;
        }
    }
    return false;
}

static char *filter_dyld_value(const char *val, const char *enabler_name) {
    if (!val || val[0] == '\0') return NULL;
    size_t vlen = strlen(val);
    char *out = (char *)malloc(vlen + 1);
    if (!out) return NULL;
    out[0] = '\0';

    const char *p = val;
    bool first = true;
    while (*p) {
        const char *colon = strchr(p, ':');
        size_t len = colon ? (size_t)(colon - p) : strlen(p);
        if (len > 0) {
            bool is_enabler = false;
            if (enabler_name && enabler_name[0] != '\0') {
                char *entry = (char *)malloc(len + 1);
                if (entry) {
                    memcpy(entry, p, len);
                    entry[len] = '\0';
                    if (strstr(entry, enabler_name) != NULL) is_enabler = true;
                    free(entry);
                }
            }
            if (!is_enabler) {
                if (!first) strcat(out, ":");
                strncat(out, p, len);
                first = false;
            }
        }
        if (!colon) break;
        p = colon + 1;
    }

    if (out[0] == '\0') {
        free(out);
        return NULL;
    }
    return out;
}

char **env_filter_build(const char *path, char *const envp[], const char *enabler_name) {
    if (!envp || is_steam_process_path(path)) return NULL;

    const char *dyld_prefix = "DYLD_INSERT_LIBRARIES=";
    size_t dyld_plen = strlen(dyld_prefix);
    size_t count = 0;
    ssize_t dyld_idx = -1;

    while (envp[count] != NULL) {
        if (dyld_idx < 0 && strncmp(envp[count], dyld_prefix, dyld_plen) == 0) {
            dyld_idx = (ssize_t)count;
        }
        count++;
    }
    if (dyld_idx < 0) return NULL;

    bool is_compat_launch = has_nonempty_var(envp, "STEAM_COMPAT_DATA_PATH=");
    char *filtered_val = NULL;
    if (!is_compat_launch) {
        filtered_val = filter_dyld_value(envp[dyld_idx] + dyld_plen, enabler_name);
        if (filtered_val && strcmp(filtered_val, envp[dyld_idx] + dyld_plen) == 0) {
            free(filtered_val);
            return NULL; /* Enabler wasn't in DYLD_INSERT_LIBRARIES; nothing to change. */
        }
    }

    char **out = (char **)calloc(count + 1, sizeof(char *));
    if (!out) {
        free(filtered_val);
        return NULL;
    }

    size_t out_i = 0;
    for (size_t i = 0; i < count; i++) {
        if ((ssize_t)i == dyld_idx) {
            if (!is_compat_launch && filtered_val) {
                size_t len = dyld_plen + strlen(filtered_val) + 1;
                char *kv = (char *)malloc(len);
                if (!kv) {
                    free(filtered_val);
                    env_filter_free(out);
                    return NULL;
                }
                snprintf(kv, len, "%s%s", dyld_prefix, filtered_val);
                out[out_i++] = kv;
            }
            continue;
        }
        out[out_i] = strdup(envp[i]);
        if (!out[out_i]) {
            free(filtered_val);
            env_filter_free(out);
            return NULL;
        }
        out_i++;
    }
    out[out_i] = NULL;
    free(filtered_val);
    return out;
}

void env_filter_free(char **envp) {
    if (!envp) return;
    for (size_t i = 0; envp[i] != NULL; i++) {
        free(envp[i]);
    }
    free(envp);
}
