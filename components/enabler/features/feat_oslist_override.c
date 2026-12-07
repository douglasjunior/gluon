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
    if (!caller_vm || caller_vm < sc->text_vmaddr || caller_vm + 320 > sc->text_vmaddr + sc->text_size) {
        return true; /* Caller unavailable; accept string-based match. */
    }
    size_t start = (size_t)(caller_vm - sc->text_vmaddr);
    for (size_t off = 0; off < 320; off += 4) {
        const uint8_t *p = sc->text + start + off;
        uint32_t insn = (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
        uint64_t target = 0;
        if (macho_decode_bl(insn, caller_vm + off, &target) && target == func_vm) {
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

    uint64_t xref_pc = 0;
    uint64_t func_vm = macho_image_find_func_by_string(sc, db->oslist_override_str, 512, &xref_pc);
    if (!func_vm) {
        gluon_log_error("oslist_override: failed to locate %s", db->oslist_override_str);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "anchor not found");
        return false;
    }
    if (!verify_called_from_compat_enable(sc, func_vm)) {
        gluon_log_warn("oslist_override: 0x%llx not directly called from BIsCompatibilityToolEnabled, continuing",
                       (unsigned long long)func_vm);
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
