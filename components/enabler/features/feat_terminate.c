#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "core/enabler_log.h"
#include "features/terminate_policy.h"

#include <libproc.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

enum { TERMINATE_MAX_ANCESTOR_HOPS = 6 };

static const char *k_feature = "terminate_fallback";
static const char *k_gluon_compat_tool_id = "gluon_proton";

static bool (*orig_terminate_by_pid)(pid_t pid) = NULL;
static char g_gluon_runtime_dir[PATH_MAX];

static void resolve_gluon_runtime_dir(const EnablerConfig *cfg) {
    g_gluon_runtime_dir[0] = '\0';
    if (cfg->compat_tools_dir[0] == '\0') return;
    char link_path[PATH_MAX];
    snprintf(link_path, sizeof(link_path), "%s/%s", cfg->compat_tools_dir, k_gluon_compat_tool_id);
    if (!realpath(link_path, g_gluon_runtime_dir)) {
        g_gluon_runtime_dir[0] = '\0';
    }
}

static bool is_safe_game_target(pid_t pid) {
    pid_t self = getpid();
    if (pid <= 1 || pid == self) return false;

    char paths[TERMINATE_MAX_ANCESTOR_HOPS][PROC_PIDPATHINFO_MAXSIZE];
    const char *ptrs[TERMINATE_MAX_ANCESTOR_HOPS];
    size_t count = 0;

    pid_t cur = pid;
    for (int hop = 0; hop < TERMINATE_MAX_ANCESTOR_HOPS && cur > 1; hop++) {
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

bool feat_terminate_init(const EnablerConfig *cfg, SteamclientCtx *ctx) {
    if (enabler_feature_check_disabled(cfg, k_feature)) return false;

    const TerminateLoc *loc = &ctx->terminate;
    if (!loc->ok) {
        return enabler_feature_fail(cfg, k_feature, loc->fail_reason ? loc->fail_reason : "anchor not found",
                                    loc->fail_reason ? loc->fail_reason : "failed to locate TerminateProcessByPid");
    }

    resolve_gluon_runtime_dir(cfg);

    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, loc->func_vm), (void *)hook_terminate_by_pid,
         (void **)&orig_terminate_by_pid, "TerminateProcessByPid"},
    };
    if (!enabler_feature_install_hooks(cfg, k_feature, specs, 1)) {
        return false;
    }

    char detail[96];
    snprintf(detail, sizeof(detail), "hooked at 0x%llx", (unsigned long long)loc->func_vm);
    return enabler_feature_ok(cfg, k_feature, detail);
}
