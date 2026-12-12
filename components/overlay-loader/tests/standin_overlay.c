/* A stand-in for Valve's overlay and for Gluon's shim in tests and smoke checks: it appends one line to the file named
 * by GLUON_STANDIN_MARKER each time its constructor or a shim entry point runs, naming the process. Built twice, as
 * the "overlay" and as the "shim" (-DSTANDIN_SHIM, which also exports gluon_overlay_shim_install). */
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#ifdef STANDIN_SHIM
#define STANDIN_NAME "shim"
#else
#define STANDIN_NAME "overlay"
#endif

static void mark(const char *event) {
    const char *path = getenv("GLUON_STANDIN_MARKER");
    if (path == NULL) return;
    FILE *file = fopen(path, "a");
    if (file == NULL) return;
    fprintf(file, "%s %s pid=%d program=%s\n", STANDIN_NAME, event, getpid(), getprogname());
    fclose(file);
}

__attribute__((constructor)) static void standin_loaded(void) {
    mark("loaded");
}

#ifdef STANDIN_SHIM
__attribute__((visibility("default"))) void gluon_overlay_shim_install(void) {
    mark("installed");
}

__attribute__((visibility("default"))) void gluon_overlay_shim_set_active(int active) {
    mark(active ? "active" : "inactive");
}
#endif
