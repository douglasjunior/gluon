#ifndef GLUON_ENABLER_HOOKS_H
#define GLUON_ENABLER_HOOKS_H

#include <stdbool.h>
#include <stddef.h>

typedef struct {
    void *target;
    void *replacement;
    void **orig_out;
    const char *name;
} EnablerHookSpec;

/* Installs every hook in specs; on any failure, destroys already-installed hooks in reverse
 * order, clears *orig_out to NULL, and sets *failed_name (if non-NULL). */
bool enabler_hooks_install_all(const EnablerHookSpec *specs, size_t count, const char **failed_name);

#endif
