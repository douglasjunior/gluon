#include "features/enabler_features.h"

#include "core/enabler_log.h"
#include "core/enabler_status.h"
#include "dobby.h"

#include <stdio.h>
#include <string.h>

static const char *k_feature = "oslist_override";

static bool (*orig_get_oslist_override)(void *this_ptr, uint32_t appid, const char *target_os,
                                        const char **out_from_os, bool allow_wildcard,
                                        const char **out_arch) = NULL;

static bool hook_get_oslist_override(void *this_ptr, uint32_t appid, const char *target_os,
                                     const char **out_from_os, bool allow_wildcard, const char **out_arch) {
    if (orig_get_oslist_override(this_ptr, appid, target_os, out_from_os, allow_wildcard, out_arch)) {
        return true;
    }
    if (!allow_wildcard &&
        orig_get_oslist_override(this_ptr, appid, target_os, out_from_os, true, out_arch)) {
        return true;
    }
    if (target_os && strstr(target_os, "macos") != NULL) {
        if (out_from_os) *out_from_os = "windows";
        if (out_arch) *out_arch = NULL;
        return true;
    }
    return false;
}

static bool verify_called_from_compat_enable(const MachoImage *sc, uint64_t func_vm) {
    uint64_t caller_vm = enabler_get_compat_enable_vmaddr();
    if (!caller_vm || caller_vm < sc->text_vmaddr || caller_vm >= sc->text_vmaddr + sc->text_size) {
        return false;
    }
    uint64_t limit = caller_vm + 512;
    if (limit > sc->text_vmaddr + sc->text_size) limit = sc->text_vmaddr + sc->text_size;
    for (uint64_t pc = caller_vm; pc < limit; pc += 4) {
        const uint8_t *p = sc->text + (size_t)(pc - sc->text_vmaddr);
        uint32_t insn = (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
        if (insn == 0xd65f03c0u) break; /* ret */
        uint64_t target = 0;
        if (macho_decode_bl(insn, pc, &target) && target == func_vm) {
            return true;
        }
    }
    return false;
}

bool feat_oslist_override_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *sc) {
    if (enabler_config_is_disabled(cfg, k_feature)) {
        enabler_status_write_feature(cfg->status_file, k_feature, "skipped", cfg->steam_build, "disabled by env");
        return false;
    }

    uint64_t str_vm = macho_image_find_string(sc, db->oslist_override_str);
    if (!str_vm) {
        gluon_log_error("oslist_override: failed to locate %s", db->oslist_override_str);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "anchor not found");
        return false;
    }

    uint64_t pcs[32];
    size_t n = macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, 32);
    if (n == 0) {
        gluon_log_error("oslist_override: no xrefs for %s", db->oslist_override_str);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "anchor not found");
        return false;
    }

    uint64_t func_vm = 0;
    for (size_t i = 0; i < n; i++) {
        uint64_t cand = macho_find_prologue_back(sc->text, sc->text_size, sc->text_vmaddr, pcs[i], 512);
        if (cand && verify_called_from_compat_enable(sc, cand)) {
            func_vm = cand;
            break;
        }
    }
    if (!func_vm) {
        gluon_log_error("oslist_override: no xref called from BIsCompatibilityToolEnabled (%zu candidates)", n);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "caller check failed");
        return false;
    }

    void *target = macho_image_ptr(sc, func_vm);
    if (DobbyHook(target, (void *)hook_get_oslist_override, (void **)&orig_get_oslist_override) != 0) {
        gluon_log_error("oslist_override: DobbyHook failed at 0x%llx", (unsigned long long)func_vm);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }

    char detail[96];
    snprintf(detail, sizeof(detail), "hooked at 0x%llx", (unsigned long long)func_vm);
    gluon_log_info("oslist_override: %s", detail);
    enabler_status_write_feature(cfg->status_file, k_feature, "ok", cfg->steam_build, detail);
    return true;
}
