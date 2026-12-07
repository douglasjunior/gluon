#ifndef GLUON_ENABLER_FEATURES_H
#define GLUON_ENABLER_FEATURES_H

#include "core/enabler_config.h"
#include "locator/anchor_db.h"
#include "locator/steamclient_locate.h"

#include <stdbool.h>

/* Feature initializers; each returns true if active, false if failed/skipped, and writes status. */
bool feat_compat_enable_init(const EnablerConfig *cfg, SteamclientCtx *ctx);
bool feat_oslist_override_init(const EnablerConfig *cfg, SteamclientCtx *ctx);
bool feat_compat_webui_init(const EnablerConfig *cfg, SteamclientCtx *ctx);
bool feat_terminate_init(const EnablerConfig *cfg, SteamclientCtx *ctx);

bool feat_webpatch_init(const EnablerConfig *cfg, const AnchorDB *db);
bool feat_spawn_filter_init(const EnablerConfig *cfg);

#endif
