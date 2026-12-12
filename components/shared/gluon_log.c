#include "gluon_log.h"

#include <stdio.h>

void gluon_logv(const char *area, const char *format, va_list args) {
    fprintf(stderr, "gluon: %s: ", area);
    vfprintf(stderr, format, args);
    fputc('\n', stderr);
    fflush(stderr);
}

void gluon_log(const char *area, const char *format, ...) {
    va_list args;
    va_start(args, format);
    gluon_logv(area, format, args);
    va_end(args);
}
