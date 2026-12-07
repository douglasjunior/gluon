#ifndef GLUON_ENABLER_LOG_H
#define GLUON_ENABLER_LOG_H

#include <stdbool.h>

void gluon_log_init(const char *log_setting);
void gluon_log_info(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void gluon_log_warn(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void gluon_log_error(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
bool gluon_log_verbose(void);

#endif
