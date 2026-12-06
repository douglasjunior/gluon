#include "overlay_log.h"

#include <stdarg.h>
#include <stdio.h>

void gluon_overlay_log(const char *fmt, ...)
{
    va_list args;

    fputs("gluon: overlay: ", stderr);
    va_start(args, fmt);
    vfprintf(stderr, fmt, args);
    va_end(args);
    fputc('\n', stderr);
    fflush(stderr);
}
