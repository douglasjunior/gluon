#include "features/enabler_features.h"

#include "core/enabler_log.h"
#include "core/enabler_status.h"
#include "dobby.h"
#include "features/env_filter.h"

#include <dlfcn.h>
#include <spawn.h>

static const char *k_feature = "spawn_filter";
static const char *k_enabler_name = "libgluon_enabler.dylib";

static int (*orig_execve)(const char *path, char *const argv[], char *const envp[]) = NULL;
static int (*orig_posix_spawn)(pid_t *pid, const char *path, const posix_spawn_file_actions_t *file_actions,
                               const posix_spawnattr_t *attrp, char *const argv[], char *const envp[]) = NULL;
static int (*orig_posix_spawnp)(pid_t *pid, const char *file, const posix_spawn_file_actions_t *file_actions,
                                const posix_spawnattr_t *attrp, char *const argv[], char *const envp[]) = NULL;

static int hook_execve(const char *path, char *const argv[], char *const envp[]) {
    if (!orig_execve) return -1;
    char **filtered = env_filter_build(path, envp, k_enabler_name);
    int rc = orig_execve(path, argv, filtered ? filtered : envp);
    env_filter_free(filtered);
    return rc;
}

static int hook_posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *file_actions,
                            const posix_spawnattr_t *attrp, char *const argv[], char *const envp[]) {
    if (!orig_posix_spawn) return -1;
    char **filtered = env_filter_build(path, envp, k_enabler_name);
    int rc = orig_posix_spawn(pid, path, file_actions, attrp, argv, filtered ? filtered : envp);
    env_filter_free(filtered);
    return rc;
}

static int hook_posix_spawnp(pid_t *pid, const char *file, const posix_spawn_file_actions_t *file_actions,
                             const posix_spawnattr_t *attrp, char *const argv[], char *const envp[]) {
    if (!orig_posix_spawnp) return -1;
    char **filtered = env_filter_build(file, envp, k_enabler_name);
    int rc = orig_posix_spawnp(pid, file, file_actions, attrp, argv, filtered ? filtered : envp);
    env_filter_free(filtered);
    return rc;
}

bool feat_spawn_filter_init(const EnablerConfig *cfg) {
    if (enabler_config_is_disabled(cfg, k_feature)) {
        enabler_status_write_feature(cfg->status_file, k_feature, "skipped", cfg->steam_build, "disabled by env");
        return false;
    }

    void *p_execve = dlsym(RTLD_DEFAULT, "execve");
    void *p_spawn = dlsym(RTLD_DEFAULT, "posix_spawn");
    void *p_spawnp = dlsym(RTLD_DEFAULT, "posix_spawnp");
    if (!p_execve || !p_spawn || !p_spawnp) {
        gluon_log_error("spawn_filter: failed to resolve execve/posix_spawn/posix_spawnp");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "symbol not found");
        return false;
    }

    if (DobbyHook(p_execve, (void *)hook_execve, (void **)&orig_execve) != 0) {
        orig_execve = NULL;
        gluon_log_error("spawn_filter: DobbyHook execve failed");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }
    if (DobbyHook(p_spawn, (void *)hook_posix_spawn, (void **)&orig_posix_spawn) != 0) {
        DobbyDestroy(p_execve);
        orig_execve = NULL;
        orig_posix_spawn = NULL;
        gluon_log_error("spawn_filter: DobbyHook posix_spawn failed");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }
    if (DobbyHook(p_spawnp, (void *)hook_posix_spawnp, (void **)&orig_posix_spawnp) != 0) {
        DobbyDestroy(p_spawn);
        DobbyDestroy(p_execve);
        orig_posix_spawnp = NULL;
        orig_posix_spawn = NULL;
        orig_execve = NULL;
        gluon_log_error("spawn_filter: DobbyHook posix_spawnp failed");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }

    gluon_log_info("spawn_filter: hooks installed");
    enabler_status_write_feature(cfg->status_file, k_feature, "ok", cfg->steam_build, "hooks installed");
    return true;
}
