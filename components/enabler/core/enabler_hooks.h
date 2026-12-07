#ifndef GLUON_ENABLER_HOOKS_H
#define GLUON_ENABLER_HOOKS_H

#include <stdbool.h>
#include <stddef.h>

/* Hooks are plain C functions that Steam calls with its own arguments, so they cannot receive a context pointer.
 * Each feature therefore keeps what its hooks need (the original functions, resolved addresses, settings) in one
 * file-level struct that lives as long as the process. An original pointer reads NULL only if the feature's hook
 * set was rolled back; hooks treat that as "do nothing harmful". */
typedef struct {
    void *target;
    void *replacement;
    void **original;
    const char *name;
} EnablerHookSpec;

/* Installs all hooks or none: on a failure the ones already installed are removed, their originals set to NULL,
 * and detail names the hook that failed. */
bool enabler_install_hooks(const EnablerHookSpec *specs, size_t count, char *detail, size_t detail_cap);

#endif
