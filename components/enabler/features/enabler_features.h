#ifndef GLUON_ENABLER_FEATURES_H
#define GLUON_ENABLER_FEATURES_H

#include "core/enabler_config.h"
#include "locator/anchor_db.h"

#include <stdbool.h>

/* The features that do not hook steamclient.dylib (those are in steamclient_features.h). Each writes its status. */
bool feat_webpatch_init(const EnablerConfig *cfg, const AnchorDB *db);
bool feat_spawn_filter_init(const EnablerConfig *cfg);

#endif
