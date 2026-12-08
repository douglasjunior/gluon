#ifndef GLUON_OVERLAY_LOG_H
#define GLUON_OVERLAY_LOG_H

/* Writes a formatted diagnostic line prefixed with "gluon: overlay: " to stderr. */
void gluon_overlay_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

#endif
