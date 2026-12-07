#ifndef GLUON_STEAMCLIENT_FEATURES_H
#define GLUON_STEAMCLIENT_FEATURES_H

#include "core/enabler_config.h"
#include "locator/steamclient_locate.h"

#include <stdbool.h>
#include <stddef.h>

typedef enum {
    FEATURE_OK,
    FEATURE_FAILED,
    FEATURE_SKIPPED,
} FeatureOutcome;

/* A feature that hooks steamclient.dylib. steamclient_features_install runs the common steps (disabled by the
 * user? dependency installed? code located?) and writes its status; the feature only installs its hooks. */
typedef struct {
    const char *name;
    const char *depends_on; /* a feature listed before it that must have installed, or NULL */
    /* NULL when the locator found everything the feature needs, else why not. */
    const char *(*not_located)(const SteamclientCtx *ctx);
    /* Installs the hooks; on success writes what was hooked to detail, on failure why not. */
    bool (*install)(const EnablerConfig *cfg, SteamclientCtx *ctx, char *detail, size_t detail_cap);
} SteamclientFeature;

extern const SteamclientFeature feat_compat_enable;
extern const SteamclientFeature feat_oslist_override;
extern const SteamclientFeature feat_compat_webui;
extern const SteamclientFeature feat_terminate_fallback;

/* A feature whose dependency did not install is skipped when the user disabled that dependency, and failed
 * otherwise, so the notice in the app points at the cause. */
static inline FeatureOutcome feature_outcome_without_dependency(FeatureOutcome dependency) {
    return dependency == FEATURE_SKIPPED ? FEATURE_SKIPPED : FEATURE_FAILED;
}

void steamclient_features_install(const EnablerConfig *cfg, SteamclientCtx *ctx);
/* Reports every steamclient feature as not installed (skipped if disabled), with reason as the detail. */
void steamclient_features_refuse(const EnablerConfig *cfg, const char *reason);

#endif
