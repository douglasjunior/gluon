#ifndef GLUON_ENABLER_FEATURES_H
#define GLUON_ENABLER_FEATURES_H

#include "core/enabler_config.h"
#include "locator/anchor_db.h"
#include "locator/macho_scan.h"

#include <stdbool.h>
#include <stdint.h>

/* Feature initializers; each returns true if active, false if failed/skipped, and writes status. */
bool feat_compat_enable_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *sc);
bool feat_oslist_override_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *sc);
bool feat_compat_webui_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *sc);
bool feat_terminate_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *sc);

bool feat_webpatch_init(const EnablerConfig *cfg, const AnchorDB *db);
bool feat_spawn_filter_init(const EnablerConfig *cfg);

/* Shared state between steamclient features. */
void *enabler_get_compat_manager(void);
uint64_t enabler_get_compat_enable_vmaddr(void);

#endif
