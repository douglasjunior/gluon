#include "core/enabler_report.h"

#include "core/enabler_log.h"
#include "core/enabler_status.h"

static void report(const EnablerConfig *cfg, const char *feature, const char *state, const char *detail) {
    enabler_status_write_feature(cfg->status_file, feature, state, cfg->steam_build, detail);
}

bool enabler_report_if_disabled(const EnablerConfig *cfg, const char *feature) {
    if (!enabler_config_is_disabled(cfg, feature)) return false;
    report(cfg, feature, "skipped", "disabled by GLUON_ENABLER_DISABLE");
    return true;
}

bool enabler_report_ok(const EnablerConfig *cfg, const char *feature, const char *detail) {
    gluon_log_info("%s: %s", feature, detail);
    report(cfg, feature, "ok", detail);
    return true;
}

bool enabler_report_failed(const EnablerConfig *cfg, const char *feature, const char *detail) {
    gluon_log_error("%s: %s", feature, detail);
    report(cfg, feature, "failed", detail);
    return false;
}

bool enabler_report_skipped(const EnablerConfig *cfg, const char *feature, const char *detail) {
    gluon_log_info("%s: skipped (%s)", feature, detail);
    report(cfg, feature, "skipped", detail);
    return false;
}

void enabler_report_pending(const EnablerConfig *cfg, const char *feature, const char *detail) {
    gluon_log_info("%s: pending (%s)", feature, detail);
    report(cfg, feature, "pending", detail);
}
