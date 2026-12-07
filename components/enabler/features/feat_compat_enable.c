#include "features/steamclient_features.h"

#include "core/enabler_hooks.h"
#include "core/enabler_log.h"
#include "dobby.h"

#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Hook state (see enabler_hooks.h). */
static struct {
    SteamclientCtx *ctx;
    bool (*orig_bis_compat_enabled)(void *this_ptr, uint32_t appid);
} g_compat_enable_hook;

/* Steam asks whether compatibility tools are enabled; force the flag on and remember the manager for compat_webui. */
static bool hook_bis_compat_enabled(void *compat_mgr, uint32_t appid) {
    if (!g_compat_enable_hook.orig_bis_compat_enabled) return false;
    if (compat_mgr) {
        SteamclientCtx *ctx = g_compat_enable_hook.ctx;
        atomic_store_explicit(&ctx->compat_mgr, compat_mgr, memory_order_release);
        uint8_t *enabled = (uint8_t *)compat_mgr + ctx->compat_enable.flag_offset;
        if (*enabled == 0) {
            *enabled = 1;
            gluon_log_info("compat_enable: turned compatibility tools on");
        }
    }
    return g_compat_enable_hook.orig_bis_compat_enabled(compat_mgr, appid);
}

/* The CCompatManager constructor sets the enabled flag with `cset` from "host is Linux". Rewriting that instruction to
 * `mov wN, #1` makes Steam load the compatibility tools in compatibilitytools.d at startup, before the hook above
 * runs for the first time. Without it the hook still enables Steam Play, only later. */
static uint64_t patch_constructor_flag(const MachoImage *sc, const CompatEnableLoc *loc) {
    if (!loc->ctor_cset_vm) {
        gluon_log_warn("compat_enable: ctor cset not found; relying on BIsCompatibilityToolEnabled hook");
        return 0;
    }
    uint32_t mov_w_1 = macho_encode_movz_w_imm16(loc->ctor_cset_reg, 1);
    uint8_t patch_bytes[4];
    memcpy(patch_bytes, &mov_w_1, sizeof(patch_bytes));
    if (DobbyCodePatch(macho_image_ptr(sc, loc->ctor_cset_vm), patch_bytes, 4) == 0) {
        return loc->ctor_cset_vm;
    }
    gluon_log_warn("compat_enable: ctor cset patch failed; relying on BIsCompatibilityToolEnabled hook");
    return 0;
}

static void ensure_compat_tools_path(const EnablerConfig *cfg) {
    const char *existing = getenv("STEAM_EXTRA_COMPAT_TOOLS_PATHS");
    if ((existing && existing[0] != '\0') || cfg->compat_tools_dir[0] == '\0') return;
    setenv("STEAM_EXTRA_COMPAT_TOOLS_PATHS", cfg->compat_tools_dir, 0);
    gluon_log_info("compat_enable: set STEAM_EXTRA_COMPAT_TOOLS_PATHS=%s", cfg->compat_tools_dir);
}

static const char *not_located(const SteamclientCtx *ctx) {
    return ctx->compat_enable.ok ? NULL : ctx->compat_enable.fail_reason;
}

static bool install(const EnablerConfig *cfg, SteamclientCtx *ctx, char *detail, size_t detail_cap) {
    const CompatEnableLoc *loc = &ctx->compat_enable;
    ensure_compat_tools_path(cfg);
    g_compat_enable_hook.ctx = ctx;
    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, loc->func_vm), (void *)hook_bis_compat_enabled,
         (void **)&g_compat_enable_hook.orig_bis_compat_enabled, "BIsCompatibilityToolEnabled"},
    };
    if (!enabler_install_hooks(specs, 1, detail, detail_cap)) return false;
    uint64_t patched_cset = patch_constructor_flag(&ctx->sc, loc);
    snprintf(detail, detail_cap, "hooked at 0x%llx (flag +%u, cset=0x%llx)", (unsigned long long)loc->func_vm,
             loc->flag_offset, (unsigned long long)patched_cset);
    return true;
}

const SteamclientFeature feat_compat_enable = {"compat_enable", NULL, not_located, install};
