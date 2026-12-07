#ifndef GLUON_ENABLER_FEATURE_H
#define GLUON_ENABLER_FEATURE_H

#include "core/enabler_config.h"

#include <stdbool.h>

/* Returns true (and logs + writes "skipped") if feature is disabled via GLUON_ENABLER_DISABLE. */
bool enabler_feature_check_disabled(const EnablerConfig *cfg, const char *feature);

/* Logs and writes "ok" / "failed" / "skipped" status for a feature. */
bool enabler_feature_ok(const EnablerConfig *cfg, const char *feature, const char *detail);
bool enabler_feature_fail(const EnablerConfig *cfg, const char *feature, const char *status_detail,
                          const char *log_detail);
bool enabler_feature_skip(const EnablerConfig *cfg, const char *feature, const char *detail);

#endif
