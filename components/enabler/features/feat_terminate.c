#include "features/steamclient_features.h"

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

static const char *k_gluon_compat_tool_id = "gluon_proton";

/* Hook state (see enabler_hooks.h). */
static struct {
    bool (*orig_terminate_by_pid)(pid_t pid);
    char gluon_runtime_dir[PATH_MAX];
} g_terminate_hook;

static void resolve_gluon_runtime_dir(const EnablerConfig *cfg, char *out_dir, size_t out_cap) {
    out_dir[0] = '\0';
    if (cfg->compat_tools_dir[0] == '\0') return;
    char link_path[PATH_MAX];
    snprintf(link_path, sizeof(link_path), "%s/%s", cfg->compat_tools_dir, k_gluon_compat_tool_id);
    if (out_cap < PATH_MAX || !realpath(link_path, out_dir)) {
        out_dir[0] = '\0';
    }
}

static bool is_safe_game_target(pid_t pid, const char *runtime_dir) {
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
    return terminate_is_safe_process_chain(ptrs, count, runtime_dir);
}

static bool hook_terminate_by_pid(pid_t pid) {
    if (g_terminate_hook.orig_terminate_by_pid && g_terminate_hook.orig_terminate_by_pid(pid)) {
        return true;
    }
    if (!is_safe_game_target(pid, g_terminate_hook.gluon_runtime_dir)) {
        gluon_log_warn("terminate_fallback: refused SIGTERM for non-game pid %d", (int)pid);
        return false;
    }
    if (kill(pid, SIGTERM) == 0) {
        gluon_log_info("terminate_fallback: sent SIGTERM to pid %d", (int)pid);
        return true;
    }
    return false;
}

static const char *not_located(const SteamclientCtx *ctx) {
    return ctx->terminate.ok ? NULL : ctx->terminate.fail_reason;
}

static bool install(const EnablerConfig *cfg, SteamclientCtx *ctx, char *detail, size_t detail_cap) {
    uint64_t func_vm = ctx->terminate.func_vm;
    resolve_gluon_runtime_dir(cfg, g_terminate_hook.gluon_runtime_dir, sizeof(g_terminate_hook.gluon_runtime_dir));
    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, func_vm), (void *)hook_terminate_by_pid,
         (void **)&g_terminate_hook.orig_terminate_by_pid, "TerminateProcessByPid"},
    };
    if (!enabler_install_hooks(specs, 1, detail, detail_cap)) return false;
    snprintf(detail, detail_cap, "hooked at 0x%llx", (unsigned long long)func_vm);
    return true;
}

const SteamclientFeature feat_terminate_fallback = {"terminate_fallback", NULL, not_located, install};
