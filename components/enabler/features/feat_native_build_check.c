#include "features/steamclient_features.h"

#include "core/enabler_hooks.h"

#include <dlfcn.h>
#include <stdio.h>

/* Steam's functions this feature calls (see NativeBuildCheckLoc), and its hook state (see enabler_hooks.h). */
static struct {
    bool (*orig_platform_check)(void *apps, uint32_t appid, bool host_platform);
    bool (*build_supports_os)(void *app_info, int32_t os_type);
    int32_t (*running_os_type)(void);
    void *const *app_cache_slot;
    uint32_t app_list_offset;
    void (*app_list_prepare)(void *app_list);
    void *(*app_list_find)(void *app_list, uint32_t appid);
} g_native_build;

/* The app's info, found the way the platform check finds it, or NULL. */
static void *find_app_info(uint32_t appid) {
    char *app_cache = *g_native_build.app_cache_slot;
    if (!app_cache) return NULL;
    void *app_list = app_cache + g_native_build.app_list_offset;
    g_native_build.app_list_prepare(app_list);
    return g_native_build.app_list_find(app_list, appid);
}

/* Steam asks the platform check two questions. With host_platform set (the invalid-platform tracking, which decides
 * whether the default compatibility tool applies) it judges the app's build for macOS; otherwise (the app state) it
 * judges the platform of the tool the app runs with, when it has one. A Mac build counts only when it supports the
 * running macOS: one that does not declare 64-bit support is not native, so the default tool applies to the app as it
 * does to a Windows-only one. */
static bool hook_platform_check(void *apps, uint32_t appid, bool host_platform) {
    if (!g_native_build.orig_platform_check(apps, appid, host_platform)) return false;
    if (!host_platform) return true;
    void *app_info = find_app_info(appid);
    return !app_info || g_native_build.build_supports_os(app_info, g_native_build.running_os_type());
}

static const char *not_located(const SteamclientCtx *ctx) {
    return ctx->native_build_check.failure;
}

static bool install(const EnablerConfig *cfg, SteamclientCtx *ctx, char *detail, size_t detail_cap) {
    (void)cfg;
    const NativeBuildCheckLoc *loc = &ctx->native_build_check;
    const char *os_type_symbol = ctx->db->native_build_check.os_type_symbol;
    g_native_build.running_os_type = (int32_t (*)(void))dlsym(RTLD_DEFAULT, os_type_symbol);
    if (!g_native_build.running_os_type) {
        snprintf(detail, detail_cap, "%s not found", os_type_symbol);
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
