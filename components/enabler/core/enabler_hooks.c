#include "core/enabler_hooks.h"

#include "dobby.h"

#include <stdio.h>

bool enabler_install_hooks(const EnablerHookSpec *specs, size_t count, char *detail, size_t detail_cap) {
    for (size_t i = 0; i < count; i++) {
        const EnablerHookSpec *s = &specs[i];
        if (s->target && DobbyHook(s->target, s->replacement, s->original) == 0) continue;

        snprintf(detail, detail_cap, s->target ? "hook failed: %s" : "symbol not found: %s", s->name);
        *s->original = NULL;
        while (i-- > 0) {
            DobbyDestroy(specs[i].target);
            *specs[i].original = NULL;
        }
        return false;
    }
    return true;
}
