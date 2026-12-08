#ifndef GLUON_ENABLER_REPORT_H
#define GLUON_ENABLER_REPORT_H

#include "core/enabler_config.h"

#include <stdbool.h>

/* Each helper logs and writes one status line for the feature (see the status file contract in the spec). */
bool enabler_report_if_disabled(const EnablerConfig *cfg, const char *feature);            /* "skipped" if disabled */
bool enabler_report_ok(const EnablerConfig *cfg, const char *feature, const char *detail); /* returns true */
bool enabler_report_failed(const EnablerConfig *cfg, const char *feature, const char *detail);  /* returns false */
bool enabler_report_skipped(const EnablerConfig *cfg, const char *feature, const char *detail); /* returns false */
void enabler_report_pending(const EnablerConfig *cfg, const char *feature, const char *detail);

#endif
