#include "features/steamclient_features.h"

#include "core/enabler_hooks.h"

#include <stdio.h>
#include <string.h>

static const char *k_host_os = "macos";
static const char *k_target_os = "windows";

/* Hook state (see enabler_hooks.h). */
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

static const char *not_located(const SteamclientCtx *ctx) {
    return ctx->oslist_override.ok ? NULL : ctx->oslist_override.fail_reason;
}

static bool install(const EnablerConfig *cfg, SteamclientCtx *ctx, char *detail, size_t detail_cap) {
    (void)cfg;
    uint64_t func_vm = ctx->oslist_override.func_vm;
    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, func_vm), (void *)hook_get_oslist_override,
         (void **)&g_oslist_hook.orig_get_oslist_override, "GetOSListOverrideForApp"},
    };
    if (!enabler_install_hooks(specs, 1, detail, detail_cap)) return false;
    snprintf(detail, detail_cap, "hooked at 0x%llx", (unsigned long long)func_vm);
    return true;
}

const SteamclientFeature feat_oslist_override = {"oslist_override", NULL, not_located, install};
