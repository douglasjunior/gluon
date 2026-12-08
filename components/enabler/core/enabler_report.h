#ifndef GLUON_ENABLER_REPORT_H
#define GLUON_ENABLER_REPORT_H

#include "core/enabler_config.h"

#include <stdbool.h>

/* Each helper logs and writes one status line for the feature (see the status file contract in the spec). The
 * ones that return a bool return what an init function reports for that outcome, so they can end it. */

/* Writes "skipped" and returns true when the user disabled the feature with GLUON_ENABLER_DISABLE. */
bool enabler_report_if_disabled(const EnablerConfig *cfg, const char *feature);
/* Returns true. */
bool enabler_report_ok(const EnablerConfig *cfg, const char *feature, const char *detail);
/* Returns false. */
bool enabler_report_failed(const EnablerConfig *cfg, const char *feature, const char *detail);
/* Returns false. */
bool enabler_report_skipped(const EnablerConfig *cfg, const char *feature, const char *detail);
void enabler_report_pending(const EnablerConfig *cfg, const char *feature, const char *detail);

#endif
