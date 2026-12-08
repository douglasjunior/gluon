#ifndef GLUON_ENABLER_HOOKS_H
#define GLUON_ENABLER_HOOKS_H

#include <stdbool.h>
#include <stddef.h>

/* Hooks are plain C functions that Steam calls with its own arguments, so they cannot receive a context pointer.
 * Each feature therefore keeps what its hooks need (the original functions, resolved addresses, settings) in one
 * file-level struct that lives as long as the process. */
typedef struct {
    void *target;
    void *replacement;
    void **original;
    const char *name;
} EnablerHookSpec;

/* Installs all hooks or none: on a failure the ones already installed are removed and detail names the hook that
 * failed. A removed hook's original stays callable, because the pinned Dobby never frees the relocated code
 * (DobbyDestroy only restores the patched bytes), so a call that entered the hook just before completes normally.
 *
 * Hooks never check their original for NULL. Nothing can call a hook before its original is stored: libc functions
 * are hooked from the enabler's constructor, before Steam's main starts any thread, and steamclient.dylib functions
 * from the image-added callback, before any steamclient code runs. */
bool enabler_install_hooks(const EnablerHookSpec *specs, size_t count, char *detail, size_t detail_cap);

#endif
