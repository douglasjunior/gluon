#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "features/env_filter.h"

#include <dlfcn.h>
#include <spawn.h>

static const char *k_feature = "spawn_filter";
static const char *k_enabler_name = "libgluon_enabler.dylib";

/* C POSIX hooks carry no user-data parameter, so this single struct holds original pointers. */
static struct {
    int (*orig_execve)(const char *path, char *const argv[], char *const envp[]);
    int (*orig_posix_spawn)(pid_t *pid, const char *path, const posix_spawn_file_actions_t *file_actions,
                            const posix_spawnattr_t *attrp, char *const argv[], char *const envp[]);
    int (*orig_posix_spawnp)(pid_t *pid, const char *file, const posix_spawn_file_actions_t *file_actions,
                             const posix_spawnattr_t *attrp, char *const argv[], char *const envp[]);
} g_spawn_filter_hook;

static int hook_execve(const char *path, char *const argv[], char *const envp[]) {
    if (!g_spawn_filter_hook.orig_execve) return -1;
    char **filtered = env_filter_build(path, envp, k_enabler_name);
    int rc = g_spawn_filter_hook.orig_execve(path, argv, filtered ? filtered : envp);
    env_filter_free(filtered);
    return rc;
}

static int hook_posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *file_actions,
                            const posix_spawnattr_t *attrp, char *const argv[], char *const envp[]) {
    if (!g_spawn_filter_hook.orig_posix_spawn) return -1;
    char **filtered = env_filter_build(path, envp, k_enabler_name);
    int rc = g_spawn_filter_hook.orig_posix_spawn(pid, path, file_actions, attrp, argv, filtered ? filtered : envp);
    env_filter_free(filtered);
    return rc;
}

static int hook_posix_spawnp(pid_t *pid, const char *file, const posix_spawn_file_actions_t *file_actions,
                             const posix_spawnattr_t *attrp, char *const argv[], char *const envp[]) {
    if (!g_spawn_filter_hook.orig_posix_spawnp) return -1;
    char **filtered = env_filter_build(file, envp, k_enabler_name);
    int rc = g_spawn_filter_hook.orig_posix_spawnp(pid, file, file_actions, attrp, argv, filtered ? filtered : envp);
    env_filter_free(filtered);
    return rc;
}

bool feat_spawn_filter_init(const EnablerConfig *cfg) {
    if (enabler_feature_check_disabled(cfg, k_feature)) return false;

    void *p_execve = dlsym(RTLD_DEFAULT, "execve");
    void *p_spawn = dlsym(RTLD_DEFAULT, "posix_spawn");
    void *p_spawnp = dlsym(RTLD_DEFAULT, "posix_spawnp");
    if (!p_execve || !p_spawn || !p_spawnp) {
        return enabler_feature_fail(cfg, k_feature, "symbol not found",
                                    "failed to resolve execve/posix_spawn/posix_spawnp");
    }

    const EnablerHookSpec specs[] = {
        {p_execve, (void *)hook_execve, (void **)&g_spawn_filter_hook.orig_execve, "execve"},
        {p_spawn, (void *)hook_posix_spawn, (void **)&g_spawn_filter_hook.orig_posix_spawn, "posix_spawn"},
        {p_spawnp, (void *)hook_posix_spawnp, (void **)&g_spawn_filter_hook.orig_posix_spawnp, "posix_spawnp"},
    };
    if (!enabler_feature_install_hooks(cfg, k_feature, specs, 3)) {
        return false;
    }

    return enabler_feature_ok(cfg, k_feature, "hooks installed");
}
