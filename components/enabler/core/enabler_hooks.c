#include "core/enabler_hooks.h"

#include "dobby.h"

bool enabler_hooks_install_all(const EnablerHookSpec *specs, size_t count, const char **failed_name) {
    if (failed_name) *failed_name = NULL;
    if (!specs || count == 0) return true;

    for (size_t i = 0; i < count; i++) {
        if (!specs[i].target || !specs[i].replacement || !specs[i].orig_out ||
            DobbyHook(specs[i].target, specs[i].replacement, specs[i].orig_out) != 0) {
            if (failed_name) *failed_name = specs[i].name ? specs[i].name : "unknown";
            if (specs[i].orig_out) *specs[i].orig_out = NULL;
            while (i > 0) {
                i--;
                if (specs[i].target) {
                    DobbyDestroy(specs[i].target);
                }
                if (specs[i].orig_out) {
                    *specs[i].orig_out = NULL;
                }
            }
            return false;
        }
    }
    return true;
}
