#ifndef GLUON_STEAMSERVICE_FEATURES_H
#define GLUON_STEAMSERVICE_FEATURES_H

#include "core/enabler_config.h"
#include "locator/anchor_db.h"
#include "locator/macho_scan.h"

/* The feature that hooks steamservice.dylib, which steamclient.dylib loads into steam_osx. It writes its status. */
void feat_ceg_servicecall_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *svc);

/* Reports ceg_servicecall as not installed (skipped if disabled), with reason as the detail. */
void feat_ceg_servicecall_refuse(const EnablerConfig *cfg, const char *reason);

#endif
