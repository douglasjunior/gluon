#include "features/enabler_features.h"

#include "core/enabler_log.h"
#include "core/enabler_status.h"
#include "dobby.h"

#include <stdio.h>
#include <stdlib.h>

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

static uint32_t decode_flag_offset(const MachoImage *sc, uint64_t func_vm, uint64_t xref_pc, uint32_t hint) {
    /* Scan from xref_pc until `ret` (or +128 bytes) for `ldrb w?, [xn, #imm]` with callee-saved base (x19..x28). */
    if (!sc || xref_pc < func_vm || xref_pc < sc->text_vmaddr || xref_pc >= sc->text_vmaddr + sc->text_size) {
        return 0;
    }
    uint64_t limit = xref_pc + 128;
    if (limit > sc->text_vmaddr + sc->text_size) limit = sc->text_vmaddr + sc->text_size;
    for (uint64_t pc = xref_pc; pc < limit; pc += 4) {
        const uint8_t *p = sc->text + (size_t)(pc - sc->text_vmaddr);
        uint32_t insn = (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
        if (insn == 0xd65f03c0u) break; /* ret */
        uint8_t rt = 0, rn = 0;
        uint32_t imm = 0;
        if (macho_decode_ldrb_imm(insn, &rt, &rn, &imm) && rn >= 19 && rn <= 28 && imm >= 0x100 && imm <= 0x2000) {
            if (hint > 0 && imm != hint) {
                gluon_log_error("compat_enable: decoded flag offset 0x%x != anchor hint 0x%x", imm, hint);
                return 0;
            }
            return imm;
        }
    }
    return 0;
}

static uint64_t patch_ctor_cset(const MachoImage *sc, uint64_t func_vm, uint32_t flag_offset) {
    if (!sc || func_vm <= sc->text_vmaddr + 12) return 0;
    uint64_t scan_start = func_vm > sc->text_vmaddr + 0x8000 ? func_vm - 0x8000 : sc->text_vmaddr + 12;
    uint64_t match_pc = 0;
    uint8_t match_rt = 0;
    int matches = 0;

    for (uint64_t pc = scan_start; pc < func_vm; pc += 4) {
        const uint8_t *p = sc->text + (size_t)(pc - sc->text_vmaddr);
        uint32_t insn = (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
        /* Match `strb wt, [xn, #flag_offset]` with callee-saved xn (x19..x28). */
        if ((insn & 0xffc00000u) != 0x39000000u) continue;
        uint32_t imm12 = (insn >> 10) & 0xfffu;
        uint8_t rn = (uint8_t)((insn >> 5) & 0x1fu);
        uint8_t rt = (uint8_t)(insn & 0x1fu);
        if (imm12 != flag_offset || rn < 19 || rn > 28) continue;

        uint32_t prev1 = (uint32_t)p[-4] | ((uint32_t)p[-3] << 8) | ((uint32_t)p[-2] << 16) | ((uint32_t)p[-1] << 24);
        uint32_t prev2 = (uint32_t)p[-8] | ((uint32_t)p[-7] << 8) | ((uint32_t)p[-6] << 16) | ((uint32_t)p[-5] << 24);
        uint32_t prev3 = (uint32_t)p[-12] | ((uint32_t)p[-11] << 8) | ((uint32_t)p[-10] << 16) | ((uint32_t)p[-9] << 24);
        /* Match `bl <V_strnicmp>` + `cmp w0, #0` (0x7100001f) + `cset wt, eq` (0x1a9f17e0 | rt). */
        if ((prev1 & 0xffffffe0u) == 0x1a9f17e0u && (prev1 & 0x1fu) == rt &&
            prev2 == 0x7100001fu &&
            (prev3 & 0xfc000000u) == 0x94000000u) {
            match_pc = pc - 4;
            match_rt = rt;
            matches++;
        }
    }

    if (matches != 1) {
        gluon_log_warn("compat_enable: ctor cset expected 1 match, found %d; skipping patch", matches);
        return 0;
    }

    uint32_t mov_w_1 = 0x52800020u | match_rt;
    uint8_t patch_bytes[4] = {
        (uint8_t)(mov_w_1 & 0xffu),
        (uint8_t)((mov_w_1 >> 8) & 0xffu),
        (uint8_t)((mov_w_1 >> 16) & 0xffu),
        (uint8_t)((mov_w_1 >> 24) & 0xffu),
    };
    if (DobbyCodePatch(macho_image_ptr(sc, match_pc), patch_bytes, 4) == 0) {
        return match_pc;
    }
    return 0;
}

static void ensure_compat_tools_path(void) {
    const char *existing = getenv("STEAM_EXTRA_COMPAT_TOOLS_PATHS");
    if (existing && existing[0] != '\0') return;
    char path[1024];
    const char *steam_support = getenv("GLUON_STEAM_SUPPORT");
    if (steam_support && steam_support[0] != '\0') {
        snprintf(path, sizeof(path), "%s/compatibilitytools.d", steam_support);
    } else {
        const char *home = getenv("HOME");
        if (!home || home[0] == '\0') return;
        snprintf(path, sizeof(path), "%s/Library/Application Support/Steam/compatibilitytools.d", home);
    }
    setenv("STEAM_EXTRA_COMPAT_TOOLS_PATHS", path, 0);
    gluon_log_info("compat_enable: set STEAM_EXTRA_COMPAT_TOOLS_PATHS=%s", path);
}

bool feat_compat_enable_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *sc) {
    if (enabler_config_is_disabled(cfg, k_feature)) {
        enabler_status_write_feature(cfg->status_file, k_feature, "skipped", cfg->steam_build, "disabled by env");
        return false;
    }

    ensure_compat_tools_path();

    uint64_t xref_pc = 0;
    uint64_t func_vm = macho_image_find_func_by_string(sc, db->compat_enable_str, 256, &xref_pc);
    if (!func_vm) {
        gluon_log_error("compat_enable: failed to locate %s", db->compat_enable_str);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "anchor not found");
        return false;
    }

    uint32_t hint = db->compat_flag_offset_hint > 0 ? (uint32_t)db->compat_flag_offset_hint : 0u;
    uint32_t flag_offset = decode_flag_offset(sc, func_vm, xref_pc, hint);
    if (flag_offset == 0) {
        gluon_log_error("compat_enable: failed to validate flag offset");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "flag offset mismatch");
        return false;
    }

    g_func_vmaddr = func_vm;
    g_flag_offset = flag_offset;

    void *target = macho_image_ptr(sc, func_vm);
    if (DobbyHook(target, (void *)hook_bis_compat_enabled, (void **)&orig_bis_compat_enabled) != 0) {
        gluon_log_error("compat_enable: DobbyHook failed at 0x%llx", (unsigned long long)func_vm);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }

    uint64_t patched_cset = patch_ctor_cset(sc, func_vm, g_flag_offset);
    if (!patched_cset) {
        gluon_log_warn("compat_enable: ctor cset not patched, relying on BIsCompatibilityToolEnabled hook");
    }

    char detail[128];
    snprintf(detail, sizeof(detail), "hooked at 0x%llx (flag +0x%x, cset=0x%llx)",
             (unsigned long long)func_vm, g_flag_offset, (unsigned long long)patched_cset);
    gluon_log_info("compat_enable: %s", detail);
    enabler_status_write_feature(cfg->status_file, k_feature, "ok", cfg->steam_build, detail);
    return true;
}
