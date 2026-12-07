#include "core/enabler_feature.h"

#include "core/enabler_log.h"
#include "core/enabler_status.h"

#include <stdio.h>

bool enabler_feature_check_disabled(const EnablerConfig *cfg, const char *feature) {
    if (enabler_config_is_disabled(cfg, feature)) {
        enabler_status_write_feature(cfg->status_file, feature, "skipped", cfg->steam_build, "disabled by env");
        return true;
    }
    return false;
}

bool enabler_feature_ok(const EnablerConfig *cfg, const char *feature, const char *detail) {
    gluon_log_info("%s: %s", feature, detail ? detail : "ok");
    enabler_status_write_feature(cfg->status_file, feature, "ok", cfg->steam_build, detail ? detail : "ok");
    return true;
}

bool enabler_feature_fail(const EnablerConfig *cfg, const char *feature, const char *status_detail,
                          const char *log_detail) {
    gluon_log_error("%s: %s", feature, log_detail ? log_detail : status_detail);
    enabler_status_write_feature(cfg->status_file, feature, "failed", cfg->steam_build, status_detail);
    return false;
}

bool enabler_feature_skip(const EnablerConfig *cfg, const char *feature, const char *detail) {
    enabler_status_write_feature(cfg->status_file, feature, "skipped", cfg->steam_build, detail);
    return false;
}

bool enabler_feature_install_hooks(const EnablerConfig *cfg, const char *feature, const EnablerHookSpec *specs,
                                   size_t count) {
    const char *failed_name = NULL;
    if (enabler_hooks_install_all(specs, count, &failed_name)) {
        return true;
    }
    char detail[128];
    snprintf(detail, sizeof(detail), "hook failed: %s", failed_name ? failed_name : "unknown");
    return enabler_feature_fail(cfg, feature, detail, detail);
}
