#include "features/enabler_features.h"

#include "core/enabler_log.h"
#include "core/enabler_status.h"
#include "dobby.h"

#include <stdio.h>

static const char *k_feature = "compat_enable";

static bool (*orig_bis_compat_enabled)(void *this_ptr, uint32_t appid) = NULL;
static void *g_compat_mgr = NULL;
static uint32_t g_flag_offset = 0x810;
static uint64_t g_func_vmaddr = 0;

void *enabler_get_compat_manager(void) {
    return g_compat_mgr;
}

uint64_t enabler_get_compat_enable_vmaddr(void) {
    return g_func_vmaddr;
}

static bool hook_bis_compat_enabled(void *this_ptr, uint32_t appid) {
    if (this_ptr) {
        g_compat_mgr = this_ptr;
        uint8_t *flag = (uint8_t *)this_ptr + g_flag_offset;
        if (*flag == 0) {
            *flag = 1;
            gluon_log_info("compat_enable: forced enabled flag at +0x%x to 1", g_flag_offset);
        }
    }
    return orig_bis_compat_enabled(this_ptr, appid);
}

static uint32_t decode_flag_offset(const MachoImage *sc, uint64_t xref_pc, uint32_t fallback) {
    /* Scan up to 64 bytes after the VProf string xref for `ldrb w?, [x19, #imm]`. */
    if (!sc || xref_pc < sc->text_vmaddr || xref_pc + 64 > sc->text_vmaddr + sc->text_size) return fallback;
    size_t start = (size_t)(xref_pc - sc->text_vmaddr);
    for (size_t off = 0; off < 64; off += 4) {
        const uint8_t *p = sc->text + start + off;
        uint32_t insn = (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
        uint8_t rt = 0, rn = 0;
        uint32_t imm = 0;
        if (macho_decode_ldrb_imm(insn, &rt, &rn, &imm) && imm >= 0x100 && imm <= 0x2000) {
            return imm;
        }
    }
    return fallback;
}

bool feat_compat_enable_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *sc) {
    if (enabler_config_is_disabled(cfg, k_feature)) {
        enabler_status_write_feature(cfg->status_file, k_feature, "skipped", cfg->steam_build, "disabled by env");
        return false;
    }

    uint64_t xref_pc = 0;
    uint64_t func_vm = macho_image_find_func_by_string(sc, db->compat_enable_str, 256, &xref_pc);
    if (!func_vm) {
        gluon_log_error("compat_enable: failed to locate %s", db->compat_enable_str);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "anchor not found");
        return false;
    }

    g_func_vmaddr = func_vm;
    uint32_t hint = db->compat_flag_offset_hint > 0 ? (uint32_t)db->compat_flag_offset_hint : 0x810u;
    g_flag_offset = decode_flag_offset(sc, xref_pc, hint);

    void *target = macho_image_ptr(sc, func_vm);
    if (DobbyHook(target, (void *)hook_bis_compat_enabled, (void **)&orig_bis_compat_enabled) != 0) {
        gluon_log_error("compat_enable: DobbyHook failed at 0x%llx", (unsigned long long)func_vm);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }

    char detail[96];
    snprintf(detail, sizeof(detail), "hooked at 0x%llx (flag +0x%x)", (unsigned long long)func_vm, g_flag_offset);
    gluon_log_info("compat_enable: %s", detail);
    enabler_status_write_feature(cfg->status_file, k_feature, "ok", cfg->steam_build, detail);
    return true;
}
