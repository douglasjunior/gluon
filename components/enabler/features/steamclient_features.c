#include "features/steamclient_features.h"

#include "core/enabler_report.h"

#include <stdio.h>
#include <string.h>

static const SteamclientFeature *const k_features[] = {
    &feat_compat_enable, &feat_oslist_override,    &feat_native_build_check,
    &feat_compat_webui,  &feat_terminate_fallback, &feat_ceg_extract,
};
enum { FEATURE_COUNT = sizeof(k_features) / sizeof(k_features[0]) };

/* The outcome of the dependency called name among the features already run (a dependency is listed first). */
static FeatureOutcome dependency_outcome(const char *name, const FeatureOutcome *outcomes, size_t run_count) {
    for (size_t i = 0; i < run_count; i++) {
        if (strcmp(k_features[i]->name, name) == 0) return outcomes[i];
    }
    return FEATURE_FAILED;
}

static FeatureOutcome fail(const EnablerConfig *cfg, const SteamclientFeature *f, const char *detail) {
    enabler_report_failed(cfg, f->name, detail);
    return FEATURE_FAILED;
}

static FeatureOutcome run(const SteamclientFeature *f, const EnablerConfig *cfg, SteamclientCtx *ctx,
                          const FeatureOutcome *outcomes, size_t run_count) {
    char detail[160];
    if (enabler_report_if_disabled(cfg, f->name)) return FEATURE_SKIPPED;
    if (f->depends_on) {
        FeatureOutcome dependency = dependency_outcome(f->depends_on, outcomes, run_count);
        if (dependency != FEATURE_OK) {
            /* Skipped when the user disabled the dependency, failed otherwise, so the app's notice names the cause. */
            bool disabled = dependency == FEATURE_SKIPPED;
            snprintf(detail, sizeof(detail), "needs %s, which was %s", f->depends_on,
                     disabled ? "disabled" : "not installed");
            if (!disabled) return fail(cfg, f, detail);
            enabler_report_skipped(cfg, f->name, detail);
            return FEATURE_SKIPPED;
        }
    }
    const char *missing = f->not_located(ctx);
    if (missing) return fail(cfg, f, missing);
    if (!f->install(cfg, ctx, detail, sizeof(detail))) return fail(cfg, f, detail);
    enabler_report_ok(cfg, f->name, detail);
    return FEATURE_OK;
}

void steamclient_features_install(const EnablerConfig *cfg, SteamclientCtx *ctx) {
    FeatureOutcome outcomes[FEATURE_COUNT];
    for (size_t i = 0; i < FEATURE_COUNT; i++) outcomes[i] = run(k_features[i], cfg, ctx, outcomes, i);
}

void steamclient_features_refuse(const EnablerConfig *cfg, const char *reason) {
    for (size_t i = 0; i < FEATURE_COUNT; i++) {
        if (!enabler_report_if_disabled(cfg, k_features[i]->name)) {
            enabler_report_failed(cfg, k_features[i]->name, reason);
        }
    }
}
