#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "core/enabler_log.h"
#include "dobby.h"

#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>

static const char *k_feature = "compat_enable";

static bool (*orig_bis_compat_enabled)(void *this_ptr, uint32_t appid) = NULL;
static SteamclientCtx *g_ctx = NULL;
static _Atomic uint32_t g_flag_offset = 0;

static bool hook_bis_compat_enabled(void *this_ptr, uint32_t appid) {
    if (this_ptr && g_ctx) {
        atomic_store_explicit(&g_ctx->compat_mgr, this_ptr, memory_order_release);
        uint32_t off = atomic_load_explicit(&g_flag_offset, memory_order_acquire);
        if (off > 0) {
            uint8_t *flag = (uint8_t *)this_ptr + off;
            if (*flag == 0) {
                *flag = 1;
                gluon_log_info("compat_enable: forced enabled flag at +%u to 1", off);
            }
        }
    }
    return orig_bis_compat_enabled(this_ptr, appid);
}

static uint64_t patch_ctor_cset(const MachoImage *sc, const CompatEnableLoc *loc) {
    if (!loc->ctor_cset_vm) {
        gluon_log_warn("compat_enable: ctor cset not found; relying on BIsCompatibilityToolEnabled hook");
        return 0;
    }
    /* Encode `movz w<reg>, #1` (0x52800020 | reg). */
    uint32_t mov_w_1 = 0x52800020u | (uint32_t)(loc->ctor_cset_reg & 31u);
    uint8_t patch_bytes[4] = {
        (uint8_t)(mov_w_1 & 0xffu),
        (uint8_t)((mov_w_1 >> 8) & 0xffu),
        (uint8_t)((mov_w_1 >> 16) & 0xffu),
        (uint8_t)((mov_w_1 >> 24) & 0xffu),
    };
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

bool feat_compat_enable_init(const EnablerConfig *cfg, SteamclientCtx *ctx) {
    if (enabler_feature_check_disabled(cfg, k_feature)) return false;

    ensure_compat_tools_path(cfg);

    const CompatEnableLoc *loc = &ctx->compat_enable;
    if (!loc->ok) {
        return enabler_feature_fail(cfg, k_feature, loc->fail_reason ? loc->fail_reason : "anchor not found",
                                    loc->fail_reason ? loc->fail_reason : "failed to locate anchor");
    }

    g_ctx = ctx;
    atomic_store_explicit(&g_flag_offset, loc->flag_offset, memory_order_release);

    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, loc->func_vm), (void *)hook_bis_compat_enabled,
         (void **)&orig_bis_compat_enabled, "BIsCompatibilityToolEnabled"},
    };
    const char *failed_name = NULL;
    if (!enabler_hooks_install_all(specs, 1, &failed_name)) {
        return enabler_feature_fail(cfg, k_feature, "DobbyHook failed", "DobbyHook failed");
    }

    uint64_t patched_cset = patch_ctor_cset(&ctx->sc, loc);
    char detail[128];
    snprintf(detail, sizeof(detail), "hooked at 0x%llx (flag +%u, cset=0x%llx)",
             (unsigned long long)loc->func_vm, loc->flag_offset, (unsigned long long)patched_cset);
    return enabler_feature_ok(cfg, k_feature, detail);
}
