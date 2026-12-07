#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "core/enabler_log.h"
#include "dobby.h"

#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *k_feature = "compat_enable";

/* C Dobby hook carries no user-data parameter, so this single struct bridges the trampoline
 * to SteamclientCtx owned by enabler_init.c for the process lifetime. */
static struct {
    SteamclientCtx *ctx;
    bool (*orig_bis_compat_enabled)(void *this_ptr, uint32_t appid);
} g_compat_enable_hook;

static bool hook_bis_compat_enabled(void *this_ptr, uint32_t appid) {
    if (!g_compat_enable_hook.orig_bis_compat_enabled) return false;
    if (this_ptr && g_compat_enable_hook.ctx) {
        atomic_store_explicit(&g_compat_enable_hook.ctx->compat_mgr, this_ptr, memory_order_release);
        uint32_t off = g_compat_enable_hook.ctx->compat_enable.flag_offset;
        if (off > 0) {
            uint8_t *flag = (uint8_t *)this_ptr + off;
            if (*flag == 0) {
                *flag = 1;
                gluon_log_info("compat_enable: forced enabled flag at +%u to 1", off);
            }
        }
    }
    return g_compat_enable_hook.orig_bis_compat_enabled(this_ptr, appid);
}

static uint64_t patch_ctor_cset(const MachoImage *sc, const CompatEnableLoc *loc) {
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

bool feat_compat_enable_init(const EnablerConfig *cfg, SteamclientCtx *ctx) {
    if (enabler_feature_check_disabled(cfg, k_feature)) return false;

    ensure_compat_tools_path(cfg);

    const CompatEnableLoc *loc = &ctx->compat_enable;
    if (!loc->ok) {
        return enabler_feature_fail(cfg, k_feature, loc->fail_reason ? loc->fail_reason : "anchor not found",
                                    loc->fail_reason ? loc->fail_reason : "failed to locate anchor");
    }

    g_compat_enable_hook.ctx = ctx;

    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, loc->func_vm), (void *)hook_bis_compat_enabled,
         (void **)&g_compat_enable_hook.orig_bis_compat_enabled, "BIsCompatibilityToolEnabled"},
    };
    if (!enabler_feature_install_hooks(cfg, k_feature, specs, 1)) {
        return false;
    }

    uint64_t patched_cset = patch_ctor_cset(&ctx->sc, loc);
    char detail[128];
    snprintf(detail, sizeof(detail), "hooked at 0x%llx (flag +%u, cset=0x%llx)",
             (unsigned long long)loc->func_vm, loc->flag_offset, (unsigned long long)patched_cset);
    return enabler_feature_ok(cfg, k_feature, detail);
}
