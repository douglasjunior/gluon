#include "features/steamclient_features.h"

#include "core/enabler_feature.h"

#include <stdio.h>
#include <string.h>

static const SteamclientFeature *const k_features[] = {
    &feat_compat_enable,
    &feat_oslist_override,
    &feat_compat_webui,
    &feat_terminate_fallback,
};
enum { FEATURE_COUNT = sizeof(k_features) / sizeof(k_features[0]) };

static FeatureOutcome dependency_outcome(const char *name, const FeatureOutcome *outcomes) {
    for (size_t i = 0; i < FEATURE_COUNT; i++) {
        if (strcmp(k_features[i]->name, name) == 0) return outcomes[i];
    }
    return FEATURE_FAILED;
}

static FeatureOutcome fail(const EnablerConfig *cfg, const SteamclientFeature *f, const char *detail) {
    enabler_feature_fail(cfg, f->name, detail);
    return FEATURE_FAILED;
}

static FeatureOutcome run(const SteamclientFeature *f, const EnablerConfig *cfg, SteamclientCtx *ctx,
                          const FeatureOutcome *outcomes) {
    char detail[160];
    if (enabler_feature_check_disabled(cfg, f->name)) return FEATURE_SKIPPED;
    if (f->depends_on) {
        FeatureOutcome dependency = dependency_outcome(f->depends_on, outcomes);
        if (dependency != FEATURE_OK) {
            bool skip = feature_outcome_without_dependency(dependency) == FEATURE_SKIPPED;
            snprintf(detail, sizeof(detail), "needs %s, which was %s", f->depends_on,
                     skip ? "disabled" : "not installed");
            if (!skip) return fail(cfg, f, detail);
            enabler_feature_skip(cfg, f->name, detail);
            return FEATURE_SKIPPED;
        }
    }
    const char *missing = f->not_located(ctx);
    if (missing) return fail(cfg, f, missing);
    if (!f->install(cfg, ctx, detail, sizeof(detail))) return fail(cfg, f, detail);
    enabler_feature_ok(cfg, f->name, detail);
    return FEATURE_OK;
}


void steamclient_features_install(const EnablerConfig *cfg, SteamclientCtx *ctx) {
    FeatureOutcome outcomes[FEATURE_COUNT] = {FEATURE_FAILED};
    for (size_t i = 0; i < FEATURE_COUNT; i++) outcomes[i] = run(k_features[i], cfg, ctx, outcomes);
}

void steamclient_features_refuse(const EnablerConfig *cfg, const char *reason) {
    for (size_t i = 0; i < FEATURE_COUNT; i++) {
        if (!enabler_feature_check_disabled(cfg, k_features[i]->name)) enabler_feature_fail(cfg, k_features[i]->name, reason);
    }
}
