#include "features/steamclient_features.h"

#include "core/enabler_hooks.h"
#include "core/enabler_symbols.h"
#include "features/native_build_policy.h"

#include <limits.h>
#include <stdio.h>
#include <string.h>

/* Steam's functions this feature calls, and its hook state (see enabler_hooks.h). The locator finds each one and
 * checks that a caller of the build check passes it what find returns; the argument registers and the return types
 * are taken from Steam's callers by hand (ANCHOR-MAINTENANCE.md, step 5). prepare runs before every find in Steam's
 * code, the platform check's own lookup included, so calling it again here does what Steam does. */
static struct {
    bool (*orig_platform_check)(void *apps, uint32_t appid, bool host_platform);
    bool (*build_supports_os)(void *app_info, int32_t os_type);
    int32_t (*running_os_type)(void);
    void *const *app_cache_slot;
    uint32_t app_list_offset;
    void (*app_list_prepare)(void *app_list);
    void *(*app_list_find)(void *app_list, uint32_t appid);
} g_native_build;

/* Steam's verdict on the app's build for macOS, from the app's info found the way the platform check finds it. */
static NativeBuildVerdict judge_with_steam(uint32_t appid) {
    char *app_cache = *g_native_build.app_cache_slot;
    if (!app_cache) return NATIVE_BUILD_UNKNOWN;
    void *app_list = app_cache + g_native_build.app_list_offset;
    g_native_build.app_list_prepare(app_list);
    void *app_info = g_native_build.app_list_find(app_list, appid);
    if (!app_info) return NATIVE_BUILD_UNKNOWN;
    return g_native_build.build_supports_os(app_info, g_native_build.running_os_type()) ? NATIVE_BUILD_RUNS
                                                                                        : NATIVE_BUILD_CANNOT_RUN;
}

static bool hook_platform_check(void *apps, uint32_t appid, bool host_platform) {
    bool steam_native = g_native_build.orig_platform_check(apps, appid, host_platform);
    return native_build_counts(steam_native, host_platform, appid, judge_with_steam);
}

static const char *not_located(const SteamclientCtx *ctx) {
    return ctx->native_build_check.failure;
}

/* The library steamclient.dylib imports the OS type from, next to it: path of steamclient.dylib's folder + name. */
static bool library_next_to_steamclient(const EnablerConfig *cfg, const char *name, char *out, size_t out_cap) {
    const char *slash = strrchr(cfg->steamclient_path, '/');
    if (!slash) return false;
    int written = snprintf(out, out_cap, "%.*s/%s", (int)(slash - cfg->steamclient_path), cfg->steamclient_path, name);
    return written > 0 && (size_t)written < out_cap;
}

static bool install(const EnablerConfig *cfg, SteamclientCtx *ctx, char *detail, size_t detail_cap) {
    const NativeBuildCheckLoc *loc = &ctx->native_build_check;
    const NativeBuildCheckAnchor *anchor = &ctx->db->native_build_check;
    char library[PATH_MAX];
    if (!library_next_to_steamclient(cfg, anchor->os_type_library, library, sizeof(library)) ||
        !(g_native_build.running_os_type =
              (int32_t (*)(void))enabler_symbol_in_image(anchor->os_type_symbol, library))) {
        snprintf(detail, detail_cap, "%s not found in %s", anchor->os_type_symbol, anchor->os_type_library);
        return false;
    }
    g_native_build.build_supports_os = (bool (*)(void *, int32_t))macho_image_ptr(&ctx->sc, loc->build_check_vm);
    g_native_build.app_cache_slot = (void *const *)macho_image_ptr(&ctx->sc, loc->app_cache_slot_vm);
    g_native_build.app_list_offset = loc->app_list_offset;
    g_native_build.app_list_prepare = (void (*)(void *))macho_image_ptr(&ctx->sc, loc->app_list_prepare_vm);
    g_native_build.app_list_find = (void *(*)(void *, uint32_t))macho_image_ptr(&ctx->sc, loc->app_list_find_vm);

    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, loc->platform_check_vm), (void *)hook_platform_check,
         (void **)&g_native_build.orig_platform_check, "platform check"},
    };
    if (!enabler_install_hooks(specs, 1, detail, detail_cap)) return false;
    snprintf(detail, detail_cap, "hooked at 0x%llx", (unsigned long long)loc->platform_check_vm);
    return true;
}

const SteamclientFeature feat_native_build_check = {"native_build_check", "oslist_override", not_located, install};
