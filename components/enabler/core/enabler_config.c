#include "core/enabler_config.h"

#include "core/enabler_io.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void copy_str(char *dst, size_t dst_size, const char *src) {
    if (!dst || dst_size == 0) return;
    if (!src) {
        dst[0] = '\0';
        return;
    }
    snprintf(dst, dst_size, "%s", src);
}

static bool parse_quoted_version_value(const char *q, char *out_build, size_t out_size) {
    while (*q && isspace((unsigned char)*q)) q++;
    if (*q != '"') return false;
    q++;
    size_t i = 0;
    while (*q && *q != '"' && i + 1 < out_size) {
        if (!isdigit((unsigned char)*q)) {
            out_build[0] = '\0';
            return false;
        }
        out_build[i++] = *q++;
    }
    if (*q == '"' && i > 0) {
        out_build[i] = '\0';
        return true;
    }
    out_build[0] = '\0';
    return false;
}

bool enabler_parse_manifest_build(const char *text, char *out_build, size_t out_size) {
    if (!text || !out_build || out_size == 0) return false;
    out_build[0] = '\0';

    int depth = 0;
    bool in_quote = false;
    for (const char *p = text; *p; p++) {
        char c = *p;
        if (in_quote) {
            if (c == '\\' && p[1] != '\0') p++;
            else if (c == '"') in_quote = false;
            continue;
        }
        if (c == '{') {
            depth++;
        } else if (c == '}') {
            if (depth > 0) depth--;
        } else if (c == '"') {
            if (depth == 1 && strncmp(p, "\"version\"", 9) == 0 &&
                parse_quoted_version_value(p + 9, out_build, out_size)) {
                return true;
            }
            in_quote = true;
        }
    }
    return false;
}

static bool read_build_from_manifest(const char *manifest_path, char *out_build, size_t out_size) {
    char *buf = enabler_read_file_bounded(manifest_path, 1024 * 1024, NULL);
    if (!buf) return false;
    bool ok = enabler_parse_manifest_build(buf, out_build, out_size);
    free(buf);
    return ok;
}

static void resolve_steam_build(EnablerConfig *cfg, const char *exec_path) {
    copy_str(cfg->steam_build, sizeof(cfg->steam_build), "unknown");

    const char *build_override = getenv("GLUON_ENABLER_STEAM_BUILD");
    if (build_override && build_override[0] != '\0') {
        copy_str(cfg->steam_build, sizeof(cfg->steam_build), build_override);
        return;
    }

    if (exec_path) {
        const char *macos_dir = strstr(exec_path, "/Contents/MacOS/");
        if (macos_dir) {
            size_t prefix_len = (size_t)(macos_dir - exec_path) + strlen("/Contents/MacOS/");
            if (prefix_len + 40 < 1024) {
                char manifest[1024];
                memcpy(manifest, exec_path, prefix_len);
                snprintf(manifest + prefix_len, sizeof(manifest) - prefix_len, "package/steam_client_osx.manifest");
                if (read_build_from_manifest(manifest, cfg->steam_build, sizeof(cfg->steam_build))) {
                    return;
                }
            }
        }
    }

    if (cfg->steam_support[0] != '\0') {
        char manifest[1024];
        snprintf(manifest, sizeof(manifest),
                 "%s/Steam.AppBundle/Steam/Contents/MacOS/package/steam_client_osx.manifest", cfg->steam_support);
        (void)read_build_from_manifest(manifest, cfg->steam_build, sizeof(cfg->steam_build));
    }
}

static void load_env_paths(EnablerConfig *cfg) {
    const char *home = getenv("HOME");
    const char *app_support_env = getenv("GLUON_APP_SUPPORT");
    if (app_support_env && app_support_env[0] != '\0') {
        copy_str(cfg->app_support, sizeof(cfg->app_support), app_support_env);
    } else if (home && home[0] != '\0') {
        snprintf(cfg->app_support, sizeof(cfg->app_support), "%s/Library/Application Support/gluon", home);
    } else {
        copy_str(cfg->app_support, sizeof(cfg->app_support), "/tmp/gluon");
    }

    const char *status_env = getenv("GLUON_STEAM_STATUS_FILE");
    if (status_env && status_env[0] != '\0') {
        copy_str(cfg->status_file, sizeof(cfg->status_file), status_env);
    } else {
        snprintf(cfg->status_file, sizeof(cfg->status_file), "%s/steam-status.jsonl", cfg->app_support);
    }

    const char *anchors_env = getenv("GLUON_ENABLER_ANCHORS_DIR");
    if (anchors_env && anchors_env[0] != '\0') {
        copy_str(cfg->anchors_dir, sizeof(cfg->anchors_dir), anchors_env);
    } else {
        snprintf(cfg->anchors_dir, sizeof(cfg->anchors_dir), "%s/anchors", cfg->app_support);
    }

    const char *steam_support_env = getenv("GLUON_STEAM_SUPPORT");
    if (steam_support_env && steam_support_env[0] != '\0') {
        copy_str(cfg->steam_support, sizeof(cfg->steam_support), steam_support_env);
    } else if (home && home[0] != '\0') {
        snprintf(cfg->steam_support, sizeof(cfg->steam_support), "%s/Library/Application Support/Steam", home);
    }

    if (cfg->steam_support[0] != '\0') {
        snprintf(cfg->compat_tools_dir, sizeof(cfg->compat_tools_dir), "%s/compatibilitytools.d", cfg->steam_support);
    }
}

void enabler_config_load(EnablerConfig *cfg, const char *exec_path) {
    memset(cfg, 0, sizeof(*cfg));
    load_env_paths(cfg);
    copy_str(cfg->disable_list, sizeof(cfg->disable_list), getenv("GLUON_ENABLER_DISABLE"));
    copy_str(cfg->log_setting, sizeof(cfg->log_setting), getenv("GLUON_ENABLER_LOG"));
    resolve_steam_build(cfg, exec_path);
}

bool enabler_config_is_disabled(const EnablerConfig *cfg, const char *feature_name) {
    if (!cfg || !feature_name || cfg->disable_list[0] == '\0') return false;
    size_t flen = strlen(feature_name);
    const char *p = cfg->disable_list;
    while (*p) {
        while (*p == ',' || isspace((unsigned char)*p)) p++;
        if (!*p) break;
        const char *end = p;
        while (*end && *end != ',') end++;
        size_t len = (size_t)(end - p);
        while (len > 0 && isspace((unsigned char)p[len - 1])) len--;
        if (len == flen && strncmp(p, feature_name, flen) == 0) {
            return true;
        }
        p = *end ? end + 1 : end;
    }
    return false;
}
