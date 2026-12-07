#ifndef GLUON_ENABLER_FEATURE_H
#define GLUON_ENABLER_FEATURE_H

#include "core/enabler_config.h"

#include <stdbool.h>

/* Each helper logs and writes one status line for the feature (see the status file contract in the spec). */
bool enabler_feature_check_disabled(const EnablerConfig *cfg, const char *feature); /* "skipped" if disabled */
bool enabler_feature_ok(const EnablerConfig *cfg, const char *feature, const char *detail);   /* returns true */
bool enabler_feature_fail(const EnablerConfig *cfg, const char *feature, const char *detail); /* returns false */
bool enabler_feature_skip(const EnablerConfig *cfg, const char *feature, const char *detail); /* returns false */

#endif
