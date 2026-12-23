#include "core/enabler_config.h"

#include <ctype.h>
#include <limits.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* src may be an unset environment variable (NULL). */
static void copy_str(char *dst, size_t dst_size, const char *src) {
    if (!src) {
        dst[0] = '\0';
        return;
    }
    snprintf(dst, dst_size, "%s", src);
}

/* steamclient.dylib of the Steam the process belongs to: the one next to steam_osx or the Steam Helper, else the one in
 * Steam's support folder. */
static void resolve_steamclient_path(EnablerConfig *cfg, const char *exec_path) {
    static const char k_contents[] = "/Steam.AppBundle/Steam/Contents/";
    static const char k_steamclient[] = "MacOS/steamclient.dylib";
    const char *contents = exec_path ? strstr(exec_path, k_contents) : NULL;
    if (contents) {
        int prefix_len = (int)(contents - exec_path + (ptrdiff_t)strlen(k_contents));
        snprintf(cfg->steamclient_path, sizeof(cfg->steamclient_path), "%.*s%s", prefix_len, exec_path, k_steamclient);
    } else if (cfg->steam_support[0] != '\0') {
        snprintf(cfg->steamclient_path, sizeof(cfg->steamclient_path), "%s%s%s", cfg->steam_support, k_contents,
                 k_steamclient);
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

    snprintf(cfg->crash_guard_file, sizeof(cfg->crash_guard_file), "%s/steam-crash-guard", cfg->app_support);
    /* Not /tmp, a link to /private/tmp: the folder is opened without following links. */
    copy_str(cfg->crash_dumps_dir, sizeof(cfg->crash_dumps_dir), "/private/tmp/dumps");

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
    resolve_steamclient_path(cfg, exec_path);
}

bool enabler_config_gluon_runtime_dir(const EnablerConfig *cfg, char *out_dir, size_t out_cap) {
    static const char k_gluon_compat_tool_id[] = "gluon_proton";
    out_dir[0] = '\0';
    if (cfg->compat_tools_dir[0] == '\0' || out_cap < PATH_MAX) return false;
    char link_path[PATH_MAX];
    snprintf(link_path, sizeof(link_path), "%s/%s", cfg->compat_tools_dir, k_gluon_compat_tool_id);
    if (realpath(link_path, out_dir)) return true;
    out_dir[0] = '\0';
    return false;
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
