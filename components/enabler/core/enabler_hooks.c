#include "core/enabler_hooks.h"

#include "dobby.h"

#include <stdint.h>
#include <stdio.h>
#include <string.h>

/* The most DobbyHook writes at a target on arm64: `ldr x17, #8; br x17` and the 8-byte address. */
enum { DOBBY_PATCH_MAX_BYTES = 16 };

/* Hooks one target. The pinned Dobby writes its jump into the target before it checks whether relocating the
 * original code worked, and then fails without recording the hook, so DobbyDestroy could not undo it: put the bytes
 * back here instead. */
static bool hook_one(const EnablerHookSpec *s) {
    uint8_t saved[DOBBY_PATCH_MAX_BYTES];
    memcpy(saved, s->target, sizeof(saved));
    if (DobbyHook(s->target, s->replacement, s->original) == 0) return true;
    if (memcmp(saved, s->target, sizeof(saved)) != 0) DobbyCodePatch(s->target, saved, sizeof(saved));
    return false;
}

bool enabler_install_hooks(const EnablerHookSpec *specs, size_t count, char *detail, size_t detail_cap) {
    for (size_t i = 0; i < count; i++) {
        const EnablerHookSpec *s = &specs[i];
        if (s->target && hook_one(s)) continue;

        snprintf(detail, detail_cap, s->target ? "hook failed: %s" : "symbol not found: %s", s->name);
        while (i-- > 0) {
            DobbyDestroy(specs[i].target);
        }
        return false;
    }
    return true;
}
