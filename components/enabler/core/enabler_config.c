#include "core/enabler_config.h"

#include <ctype.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void copy_str(char *dst, size_t dst_size, const char *src) {
    if (!dst || dst_size == 0) return;
    if (!src) {
        dst[0] = '\0';
        return;
    }
    snprintf(dst, dst_size, "%s", src);
}

bool enabler_parse_manifest_build(const char *text, char *out_build, size_t out_size) {
    if (!text || !out_build || out_size == 0) return false;
    out_build[0] = '\0';

    int depth = 0;
    bool in_quote = false;
    const char *p = text;
    while (*p) {
        char c = *p;
        if (in_quote) {
            if (c == '\\' && p[1] != '\0') {
                p += 2;
                continue;
            }
            if (c == '"') in_quote = false;
            p++;
            continue;
        }
        if (c == '{') {
            depth++;
            p++;
            continue;
        }
        if (c == '}') {
            if (depth > 0) depth--;
            p++;
            continue;
        }
        if (c == '"') {
            if (depth == 1 && strncmp(p, "\"version\"", 9) == 0) {
                const char *q = p + 9;
                while (*q && isspace((unsigned char)*q)) q++;
                if (*q == '"') {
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
            }
            in_quote = true;
        }
        p++;
    }
    return false;
}

static bool read_build_from_manifest(const char *manifest_path, char *out_build, size_t out_size) {
    int fd = open(manifest_path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;

    const size_t max_bytes = 1024 * 1024;
    size_t cap = 4096;
    size_t len = 0;
    char *buf = (char *)malloc(cap);
    if (!buf) {
        close(fd);
        return false;
    }

    for (;;) {
        if (len + 1 >= cap) {
            if (cap - 1 >= max_bytes) {
                free(buf);
                close(fd);
                return false;
            }
            size_t next_cap = cap * 2;
            if (next_cap > max_bytes + 1) next_cap = max_bytes + 1;
            char *grown = (char *)realloc(buf, next_cap);
            if (!grown) {
                free(buf);
                close(fd);
                return false;
            }
            buf = grown;
            cap = next_cap;
        }
        ssize_t n = read(fd, buf + len, cap - 1 - len);
        if (n < 0) {
            free(buf);
            close(fd);
            return false;
        }
        if (n == 0) break;
        len += (size_t)n;
    }
    close(fd);
    if (len == 0) {
        free(buf);
        return false;
    }
    buf[len] = '\0';
    bool ok = enabler_parse_manifest_build(buf, out_build, out_size);
    free(buf);
    return ok;
}

void enabler_config_load(EnablerConfig *cfg, const char *exec_path) {
    memset(cfg, 0, sizeof(*cfg));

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

    copy_str(cfg->disable_list, sizeof(cfg->disable_list), getenv("GLUON_ENABLER_DISABLE"));
    copy_str(cfg->log_setting, sizeof(cfg->log_setting), getenv("GLUON_ENABLER_LOG"));

    copy_str(cfg->steam_build, sizeof(cfg->steam_build), "unknown");

    const char *build_override = getenv("GLUON_ENABLER_STEAM_BUILD");
    if (build_override && build_override[0] != '\0') {
        copy_str(cfg->steam_build, sizeof(cfg->steam_build), build_override);
        return;
    }

    /* Try manifest relative to Steam.AppBundle/Steam/Contents/MacOS/ (works for both steam_osx and Steam Helper). */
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

    const char *steam_support = getenv("GLUON_STEAM_SUPPORT");
    if (steam_support && steam_support[0] != '\0') {
        char manifest[1024];
        snprintf(manifest, sizeof(manifest),
                 "%s/Steam.AppBundle/Steam/Contents/MacOS/package/steam_client_osx.manifest", steam_support);
        if (read_build_from_manifest(manifest, cfg->steam_build, sizeof(cfg->steam_build))) {
            return;
        }
    }

    if (home && home[0] != '\0') {
        char manifest[1024];
        snprintf(manifest, sizeof(manifest),
                 "%s/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/package/"
                 "steam_client_osx.manifest",
                 home);
        (void)read_build_from_manifest(manifest, cfg->steam_build, sizeof(cfg->steam_build));
    }
}

EnablerProcessRole enabler_classify_process(const char *exec_path, int argc, char *const argv[]) {
    if (!exec_path) return ROLE_IGNORE;
    const char *slash = strrchr(exec_path, '/');
    const char *base = slash ? slash + 1 : exec_path;

    if (strcmp(base, "steam_osx") == 0) {
        bool has_shutdown = false;
        bool has_url = false;
        for (int i = 1; i < argc && argv; i++) {
            if (!argv[i]) continue;
            if (strcmp(argv[i], "-shutdown") == 0) has_shutdown = true;
            if (strncmp(argv[i], "steam://", 8) == 0) has_url = true;
        }
        if (has_shutdown) return ROLE_IGNORE;
        /* Inner Steam.AppBundle/.../steam_osx loads steamclient.dylib and may receive cold-start steam:// URLs. */
        if (strstr(exec_path, "Steam.AppBundle/") != NULL) {
            return ROLE_STEAM_OSX;
        }
        if (has_url) return ROLE_IGNORE;
        return ROLE_STEAM_LAUNCHER;
    }

    if (strcmp(base, "Steam Helper") == 0) {
        for (int i = 1; i < argc && argv; i++) {
            if (argv[i] && strncmp(argv[i], "--type=", 7) == 0) {
                return ROLE_IGNORE;
            }
        }
        return ROLE_STEAM_HELPER;
    }

    return ROLE_IGNORE;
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
