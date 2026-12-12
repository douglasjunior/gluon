#ifndef GLUON_LOG_H
#define GLUON_LOG_H

#include <stdarg.h>

/* Writes "gluon: <area>: <message>" and a newline to stderr, flushed, so the line reaches last-run.log even if the
 * process dies next. `area` names the component, with a sub-area after a colon ("overlay", "overlay: loader"). The
 * native components that run inside the game's process log through this, not through fprintf. */
void gluon_log(const char *area, const char *format, ...) __attribute__((format(printf, 2, 3)));
void gluon_logv(const char *area, const char *format, va_list args) __attribute__((format(printf, 2, 0)));

#endif
