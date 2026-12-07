#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "features/env_filter.h"

#include <dlfcn.h>
#include <spawn.h>

/* Keeps the enabler out of every process Steam starts (games, Wine, helpers): see env_filter.h for the rules. */

static const char *k_feature = "spawn_filter";
static const char *k_enabler_name = "libgluon_enabler.dylib";

/* Hook state (see enabler_hooks.h). */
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
    const EnablerHookSpec specs[] = {
        {dlsym(RTLD_DEFAULT, "execve"), (void *)hook_execve, (void **)&g_spawn_filter_hook.orig_execve, "execve"},
        {dlsym(RTLD_DEFAULT, "posix_spawn"), (void *)hook_posix_spawn, (void **)&g_spawn_filter_hook.orig_posix_spawn,
         "posix_spawn"},
        {dlsym(RTLD_DEFAULT, "posix_spawnp"), (void *)hook_posix_spawnp,
         (void **)&g_spawn_filter_hook.orig_posix_spawnp, "posix_spawnp"},
    };
    char detail[128];
    if (!enabler_install_hooks(specs, sizeof(specs) / sizeof(specs[0]), detail, sizeof(detail))) {
        return enabler_feature_fail(cfg, k_feature, detail);
    }
    return enabler_feature_ok(cfg, k_feature, "hooks installed");
}
