#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"

#include <stdio.h>
#include <string.h>

static const char *k_feature = "oslist_override";

static bool (*orig_get_oslist_override)(void *this_ptr, uint32_t appid, const char *target_os,
                                        const char **out_from_os, bool allow_wildcard,
                                        const char **out_arch) = NULL;

static bool hook_get_oslist_override(void *this_ptr, uint32_t appid, const char *target_os,
                                     const char **out_from_os, bool allow_wildcard, const char **out_arch) {
    if (orig_get_oslist_override(this_ptr, appid, target_os, out_from_os, allow_wildcard, out_arch)) {
        return true;
    }
    if (!allow_wildcard &&
        orig_get_oslist_override(this_ptr, appid, target_os, out_from_os, true, out_arch)) {
        return true;
    }
    if (target_os && strstr(target_os, "macos") != NULL) {
        if (out_from_os) *out_from_os = "windows";
        if (out_arch) *out_arch = NULL;
        return true;
    }
    return false;
}

bool feat_oslist_override_init(const EnablerConfig *cfg, SteamclientCtx *ctx) {
    if (enabler_feature_check_disabled(cfg, k_feature)) return false;

    const OslistOverrideLoc *loc = &ctx->oslist_override;
    if (!loc->ok) {
        return enabler_feature_fail(cfg, k_feature, loc->fail_reason ? loc->fail_reason : "anchor not found",
                                    loc->fail_reason ? loc->fail_reason : "failed to locate anchor");
    }

    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, loc->func_vm), (void *)hook_get_oslist_override,
         (void **)&orig_get_oslist_override, "GetOSListOverrideForApp"},
    };
    const char *failed_name = NULL;
    if (!enabler_hooks_install_all(specs, 1, &failed_name)) {
        return enabler_feature_fail(cfg, k_feature, "DobbyHook failed", "DobbyHook failed");
    }

    char detail[96];
    snprintf(detail, sizeof(detail), "hooked at 0x%llx", (unsigned long long)loc->func_vm);
    return enabler_feature_ok(cfg, k_feature, detail);
}
