#include "overlay_log.h"

#include "gluon_log.h"

#include <stdarg.h>

void gluon_overlay_log(const char *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    gluon_logv("overlay", fmt, args);
    va_end(args);
}
