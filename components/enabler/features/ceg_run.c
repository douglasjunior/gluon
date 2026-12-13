#include "features/ceg_run.h"

#include "core/enabler_log.h"
#include "features/ceg_guids.h"

#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

/* steamservice.exe only reads files, but a first run in a new prefix also creates the prefix. */
enum { CEG_RUN_TIMEOUT_MS = 180000, CEG_POLL_MS = 100, CEG_ENV_ADDED = 4, CEG_MAX_ARGS = 8 };

static const char k_launcher[] = "gluon";
static const char k_steamservice[] = "SteamService.exe";

/* Process-lifetime state: set once by ceg_run_init in the add-image callback, before any CEG job runs; the game is
 * written by Steam's DRM worker thread and read by the service thread, under g_game_lock. */
static struct {
    char launcher[PATH_MAX];
    char app_support[PATH_MAX];
    char legacycompat[PATH_MAX];
    char steamservice[PATH_MAX];
    bool ready;
} g_run;
static pthread_mutex_t g_game_lock = PTHREAD_MUTEX_INITIALIZER;
static CegGame g_game;

bool ceg_run_init(const EnablerConfig *cfg, char *detail, size_t detail_cap) {
    if (g_run.ready) return true;
    char runtime[PATH_MAX];
    if (!enabler_config_gluon_runtime_dir(cfg, runtime, sizeof(runtime))) {
        snprintf(detail, detail_cap, "Gluon's compatibility tool not found in %s", cfg->compat_tools_dir);
        return false;
    }
    snprintf(g_run.launcher, sizeof(g_run.launcher), "%s/%s", runtime, k_launcher);
    snprintf(g_run.app_support, sizeof(g_run.app_support), "%s", cfg->app_support);
    snprintf(g_run.legacycompat, sizeof(g_run.legacycompat), "%s/legacycompat", cfg->app_support);
    snprintf(g_run.steamservice, sizeof(g_run.steamservice), "%s/%s", g_run.legacycompat, k_steamservice);
    g_run.ready = true;
    return true;
}

const char *ceg_legacycompat_dir(void) {
    return g_run.legacycompat;
}

void ceg_game_set(uint32_t appid, const char *exe) {
    pthread_mutex_lock(&g_game_lock);
    g_game.appid = appid;
    snprintf(g_game.exe, sizeof(g_game.exe), "%s", exe);
    pthread_mutex_unlock(&g_game_lock);
}

bool ceg_game_get(CegGame *out) {
    pthread_mutex_lock(&g_game_lock);
    *out = g_game;
    pthread_mutex_unlock(&g_game_lock);
    return out->exe[0] != '\0';
}

/* Steam's environment with the variables a compatibility-tool launch of this game carries, replacing any present. */
static char **child_env(char added[CEG_ENV_ADDED][PATH_MAX + 32]) {
    size_t count = 0;
    while (environ[count]) count++;
    char **env = calloc(count + CEG_ENV_ADDED + 1, sizeof(char *));
    if (!env) return NULL;
    size_t n = 0;
    for (size_t i = 0; i < count; i++) {
        bool replaced = false;
        for (size_t a = 0; a < CEG_ENV_ADDED && !replaced; a++) {
            size_t key_len = (size_t)(strchr(added[a], '=') - added[a]) + 1;
            replaced = strncmp(environ[i], added[a], key_len) == 0;
        }
        if (!replaced) env[n++] = environ[i];
    }
    for (size_t a = 0; a < CEG_ENV_ADDED; a++) env[n++] = added[a];
    return env;
}

/* Waits for pid; kills it when it outlives the timeout. True when it exited with status 0. */
static bool wait_for(pid_t pid) {
    for (int waited = 0; waited < CEG_RUN_TIMEOUT_MS; waited += CEG_POLL_MS) {
        int status = 0;
        pid_t done = waitpid(pid, &status, WNOHANG);
        if (done == pid) return WIFEXITED(status) && WEXITSTATUS(status) == 0;
        if (done < 0 && errno != EINTR) return false;
        usleep(CEG_POLL_MS * 1000);
    }
    gluon_log_warn("ceg: steamservice.exe still running after %d ms, stopping it", CEG_RUN_TIMEOUT_MS);
    kill(pid, SIGKILL);
    waitpid(pid, NULL, 0);
    return false;
}

bool ceg_run_steamservice(const CegGame *game, const char *const *args, size_t arg_count) {
    char compat_data[PATH_MAX], game_dir[PATH_MAX];
    char added[CEG_ENV_ADDED][PATH_MAX + 32];
    if (!g_run.ready || arg_count > CEG_MAX_ARGS) return false;
    if (!ceg_compat_data_path(game->exe, game->appid, compat_data, sizeof(compat_data))) {
        gluon_log_warn("ceg: app %u: \"%s\" is not inside a steamapps/common folder", game->appid, game->exe);
        return false;
    }
    if (access(g_run.steamservice, R_OK) != 0) {
        gluon_log_warn("ceg: %s is missing; run Gluon's setup to fetch Valve's compatibility files",
                       g_run.steamservice);
        return false;
    }
    snprintf(game_dir, sizeof(game_dir), "%s", game->exe);
    char *slash = strrchr(game_dir, '/');
    if (slash) *slash = '\0';
    snprintf(added[0], sizeof(added[0]), "SteamAppId=%u", game->appid);
    snprintf(added[1], sizeof(added[1]), "SteamGameId=%u", game->appid);
    snprintf(added[2], sizeof(added[2]), "STEAM_COMPAT_DATA_PATH=%s", compat_data);
    snprintf(added[3], sizeof(added[3]), "STEAM_COMPAT_INSTALL_PATH=%s", game_dir);

    char *argv[CEG_MAX_ARGS + 4] = {g_run.launcher, "run", g_run.steamservice};
    for (size_t i = 0; i < arg_count; i++) argv[3 + i] = (char *)args[i];
    argv[3 + arg_count] = NULL;

    char **env = child_env(added);
    if (!env) return false;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addchdir_np(&actions, g_run.app_support);
    pid_t pid = 0;
    int rc = posix_spawn(&pid, g_run.launcher, &actions, NULL, argv, env);
    posix_spawn_file_actions_destroy(&actions);
    free(env);
    if (rc != 0) {
        gluon_log_warn("ceg: could not start %s: %s", g_run.launcher, strerror(rc));
        return false;
    }
    return wait_for(pid);
}
