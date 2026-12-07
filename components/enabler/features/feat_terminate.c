#include "features/enabler_features.h"

#include "core/enabler_log.h"
#include "core/enabler_status.h"
#include "dobby.h"
#include "features/terminate_policy.h"

#include <libproc.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

static const char *k_feature = "terminate_fallback";

static bool (*orig_terminate_by_pid)(pid_t pid) = NULL;
static char g_gluon_runtime_dir[PATH_MAX];

static void resolve_gluon_runtime_dir(void) {
    g_gluon_runtime_dir[0] = '\0';
    char link_path[PATH_MAX];
    const char *steam_support = getenv("GLUON_STEAM_SUPPORT");
    if (steam_support && steam_support[0] != '\0') {
        snprintf(link_path, sizeof(link_path), "%s/compatibilitytools.d/gluon_proton", steam_support);
    } else {
        const char *home = getenv("HOME");
        if (!home || home[0] == '\0') return;
        snprintf(link_path, sizeof(link_path), "%s/Library/Application Support/Steam/compatibilitytools.d/gluon_proton",
                 home);
    }
    if (!realpath(link_path, g_gluon_runtime_dir)) {
        g_gluon_runtime_dir[0] = '\0';
    }
}

static bool is_safe_game_target(pid_t pid) {
    pid_t self = getpid();
    if (pid <= 1 || pid == self) return false;

    char paths[6][PROC_PIDPATHINFO_MAXSIZE];
    const char *ptrs[6];
    size_t count = 0;

    pid_t cur = pid;
    for (int hop = 0; hop < 6 && cur > 1; hop++) {
        paths[count][0] = '\0';
        if (proc_pidpath(cur, paths[count], sizeof(paths[count])) > 0) {
            ptrs[count] = paths[count];
            count++;
        }
        struct proc_bsdinfo info;
        if (proc_pidinfo(cur, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != (int)sizeof(info)) {
            break;
        }
        if ((pid_t)info.pbi_ppid == cur) break;
        cur = (pid_t)info.pbi_ppid;
    }
    return terminate_is_safe_process_chain(ptrs, count, g_gluon_runtime_dir);
}

static bool hook_terminate_by_pid(pid_t pid) {
    if (orig_terminate_by_pid && orig_terminate_by_pid(pid)) {
        return true;
    }
    if (!is_safe_game_target(pid)) {
        gluon_log_warn("terminate_fallback: refused SIGTERM for non-game pid %d", (int)pid);
        return false;
    }
    if (kill(pid, SIGTERM) == 0) {
        gluon_log_info("terminate_fallback: sent SIGTERM to pid %d", (int)pid);
        return true;
    }
    return false;
}

static uint32_t read_u32(const MachoImage *sc, uint64_t vm) {
    const uint8_t *p = sc->text + (size_t)(vm - sc->text_vmaddr);
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint64_t resolve_terminate_by_pid(const MachoImage *sc, const char *step_str) {
    uint64_t step_func = macho_image_find_func_by_string(sc, step_str, 128, NULL);
    if (!step_func) return 0;

    /* Find `bl` inside step_func calling the step action function. */
    for (uint64_t pc = step_func; pc < step_func + 200 && pc + 4 <= sc->text_vmaddr + sc->text_size; pc += 4) {
        uint32_t insn = read_u32(sc, pc);
        uint64_t action_fn = 0;
        if (!macho_decode_bl(insn, pc, &action_fn)) continue;
        if (action_fn < sc->text_vmaddr || action_fn + 200 > sc->text_vmaddr + sc->text_size) continue;

        /* Look for `mov w8, #0x7d0` (2000 ms) followed within 16 bytes by `b <TerminateProcessByPid>`. */
        for (uint64_t apc = action_fn; apc < action_fn + 192; apc += 4) {
            uint32_t ainsn = read_u32(sc, apc);
            uint8_t rd = 0;
            uint32_t imm = 0;
            if (macho_decode_mov_imm16(ainsn, &rd, &imm) && imm == 2000) {
                for (uint64_t bpc = apc + 4; bpc <= apc + 16 && bpc < action_fn + 200; bpc += 4) {
                    uint64_t term_fn = 0;
                    if (macho_decode_b(read_u32(sc, bpc), bpc, &term_fn) &&
                        term_fn >= sc->text_vmaddr && term_fn + 4 <= sc->text_vmaddr + sc->text_size &&
                        macho_is_prologue_start(read_u32(sc, term_fn))) {
                        return term_fn;
                    }
                }
            }
        }
    }
    return 0;
}

bool feat_terminate_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *sc) {
    if (enabler_config_is_disabled(cfg, k_feature)) {
        enabler_status_write_feature(cfg->status_file, k_feature, "skipped", cfg->steam_build, "disabled by env");
        return false;
    }

    uint64_t func_vm = resolve_terminate_by_pid(sc, db->terminate_step_str);
    if (!func_vm) {
        gluon_log_error("terminate_fallback: failed to locate via %s", db->terminate_step_str);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "anchor not found");
        return false;
    }

    resolve_gluon_runtime_dir();

    void *target = macho_image_ptr(sc, func_vm);
    if (DobbyHook(target, (void *)hook_terminate_by_pid, (void **)&orig_terminate_by_pid) != 0) {
        gluon_log_error("terminate_fallback: DobbyHook failed at 0x%llx", (unsigned long long)func_vm);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }

    char detail[96];
    snprintf(detail, sizeof(detail), "hooked at 0x%llx", (unsigned long long)func_vm);
    gluon_log_info("terminate_fallback: %s", detail);
    enabler_status_write_feature(cfg->status_file, k_feature, "ok", cfg->steam_build, detail);
    return true;
}
