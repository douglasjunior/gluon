#include "features/steamclient_features.h"

#include "core/enabler_hooks.h"
#include "core/enabler_symbols.h"
#include "features/native_build_policy.h"

#include <limits.h>
#include <stdio.h>

/* Steam's functions this feature calls, and its hook state (see enabler_hooks.h). The locator proves which functions
 * these are, that Steam passes the build check what find returns, and the OS type it passes with it; the argument
 * registers, the return types and that Steam's app state compares that OS type with the running one before it calls
 * the build check are taken from Steam's code by hand (ANCHOR-MAINTENANCE.md, step 5). prepare runs before every find
 * in Steam's code, the platform check's own lookup included, so calling it again here does what Steam does. */
static struct {
    bool (*orig_platform_check)(void *apps, uint32_t appid, bool host_platform);
    bool (*build_supports_os)(void *app_info, int32_t os_type);
    int32_t (*running_os_type)(void);
    bool (*os_types_compatible)(int32_t running, int32_t required);
    int32_t build_os_type;
    void *const *app_cache_slot;
    uint32_t app_list_offset;
    void (*app_list_prepare)(void *app_list);
    void *(*app_list_find)(void *app_list, uint32_t appid);
} g_native_build;

/* Steam's verdict on the app's build for macOS: the app found the way the platform check finds it, judged the way
 * Steam's app state judges it. */
static NativeBuildVerdict judge_with_steam(uint32_t appid) {
    char *app_cache = *g_native_build.app_cache_slot;
    if (!app_cache) return native_build_verdict(false, false, false);
    void *app_list = app_cache + g_native_build.app_list_offset;
    g_native_build.app_list_prepare(app_list);
    void *app_info = g_native_build.app_list_find(app_list, appid);
    if (!app_info) return native_build_verdict(false, false, false);
    int32_t os_type = g_native_build.build_os_type;
    return native_build_verdict(true, g_native_build.os_types_compatible(g_native_build.running_os_type(), os_type),
                                g_native_build.build_supports_os(app_info, os_type));
}

static bool hook_platform_check(void *apps, uint32_t appid, bool host_platform) {
    bool steam_native = g_native_build.orig_platform_check(apps, appid, host_platform);
    return native_build_counts(steam_native, host_platform, appid, judge_with_steam);
}

static const char *not_located(const SteamclientCtx *ctx) {
    return ctx->native_build_check.failure;
}

/* Steam's OS type functions, from the library next to steamclient.dylib that steamclient.dylib imports them from. */
static bool resolve_os_type_functions(const EnablerConfig *cfg, const NativeBuildCheckAnchor *anchor, char *detail,
                                      size_t detail_cap) {
    char library[PATH_MAX];
    void *os_type = NULL, *compatible = NULL;
    if (enabler_sibling_path(cfg->steamclient_path, anchor->os_type_library, library, sizeof(library))) {
        os_type = enabler_symbol_in_image(anchor->os_type_symbol, library);
        compatible = enabler_symbol_in_image(anchor->os_compat_symbol, library);
    }
    if (!os_type || !compatible) {
        snprintf(detail, detail_cap, "%s not found in %s", os_type ? anchor->os_compat_symbol : anchor->os_type_symbol,
                 anchor->os_type_library);
        return false;
    }
    g_native_build.running_os_type = (int32_t (*)(void))os_type;
    g_native_build.os_types_compatible = (bool (*)(int32_t, int32_t))compatible;
    return true;
}

static bool install(const EnablerConfig *cfg, SteamclientCtx *ctx, char *detail, size_t detail_cap) {
    const NativeBuildCheckLoc *loc = &ctx->native_build_check;
    if (!resolve_os_type_functions(cfg, &ctx->db->native_build_check, detail, detail_cap)) return false;
    g_native_build.build_supports_os = (bool (*)(void *, int32_t))macho_image_ptr(&ctx->sc, loc->build_check_vm);
    g_native_build.build_os_type = loc->build_os_type;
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
