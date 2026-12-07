#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"

#include <stdio.h>
#include <string.h>

static const char *k_feature = "oslist_override";
static const char *k_host_os = "macos";
static const char *k_target_os = "windows";

/* C Dobby hook carries no user-data parameter, so this single struct holds the original IMP. */
static struct {
    bool (*orig_get_oslist_override)(void *this_ptr, uint32_t appid, const char *target_os,
                                     const char **out_from_os, bool allow_wildcard, const char **out_arch);
} g_oslist_hook;

static bool hook_get_oslist_override(void *this_ptr, uint32_t appid, const char *target_os,
                                     const char **out_from_os, bool allow_wildcard, const char **out_arch) {
    if (!g_oslist_hook.orig_get_oslist_override) return false;
    if (g_oslist_hook.orig_get_oslist_override(this_ptr, appid, target_os, out_from_os, allow_wildcard, out_arch)) {
        return true;
    }
    if (!allow_wildcard &&
        g_oslist_hook.orig_get_oslist_override(this_ptr, appid, target_os, out_from_os, true, out_arch)) {
        return true;
    }
    if (target_os && strstr(target_os, k_host_os) != NULL) {
        if (out_from_os) *out_from_os = k_target_os;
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
         (void **)&g_oslist_hook.orig_get_oslist_override, "GetOSListOverrideForApp"},
    };
    if (!enabler_feature_install_hooks(cfg, k_feature, specs, 1)) {
        return false;
    }

    char detail[96];
    snprintf(detail, sizeof(detail), "hooked at 0x%llx", (unsigned long long)loc->func_vm);
    return enabler_feature_ok(cfg, k_feature, detail);
}
