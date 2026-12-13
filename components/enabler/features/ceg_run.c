#include "features/ceg_run.h"

#include "core/enabler_log.h"
#include "features/ceg_guids.h"

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

/* Under Steam's own wait for a service call (about 105 s), so a hung run ends before Steam gives up on it; a first run
 * in a new prefix also creates the prefix. */
enum { CEG_RUN_TIMEOUT_MS = 90000, CEG_POLL_MS = 100, CEG_ENV_ADDED = 4, CEG_MAX_ARGS = 8 };

/* Steam's own injection variables: the child is Gluon's launcher, which sets what Wine and the game need. */
static const char *const k_dropped_env[] = {"DYLD_INSERT_LIBRARIES=", "STEAM_DYLD_INSERT_LIBRARIES="};

static const char k_launcher[] = "gluon";
static const char k_steamservice[] = "SteamService.exe";

/* Process-lifetime state: set once by ceg_run_init in the add-image callback, before any CEG job runs; the game is
 * written by Steam's DRM worker thread and read by the service thread, under g_game_lock. */
static struct {
    char launcher[PATH_MAX];
    char app_support[PATH_MAX];
    char legacycompat[PATH_MAX];
    char steamservice[PATH_MAX];
    int timeout_ms;
    bool ready;
} g_run = {.timeout_ms = CEG_RUN_TIMEOUT_MS};
static pthread_mutex_t g_game_lock = PTHREAD_MUTEX_INITIALIZER;
static CegGame g_game;

bool ceg_run_init(const EnablerConfig *cfg, char *detail, size_t detail_cap) {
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

void ceg_run_set_timeout_ms(int timeout_ms) {
    g_run.timeout_ms = timeout_ms;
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

static bool has_key(const char *entry, const char *key_eq) {
    return strncmp(entry, key_eq, strlen(key_eq)) == 0;
}

/* Steam's environment with the variables a compatibility-tool launch of this game carries (replacing any present),
 * without Steam's injection variables. */
static char **child_env(char added[CEG_ENV_ADDED][PATH_MAX + 32]) {
    size_t count = 0;
    while (environ[count]) count++;
    char **env = calloc(count + CEG_ENV_ADDED + 1, sizeof(char *));
    if (!env) return NULL;
    size_t n = 0;
    for (size_t i = 0; i < count; i++) {
        bool skip = false;
        for (size_t d = 0; d < sizeof(k_dropped_env) / sizeof(k_dropped_env[0]) && !skip; d++) {
            skip = has_key(environ[i], k_dropped_env[d]);
        }
        for (size_t a = 0; a < CEG_ENV_ADDED && !skip; a++) {
            char key[64];
            size_t key_len = (size_t)(strchr(added[a], '=') - added[a]) + 1;
            snprintf(key, sizeof(key), "%.*s", (int)key_len, added[a]);
            skip = has_key(environ[i], key);
        }
        if (!skip) env[n++] = environ[i];
    }
    for (size_t a = 0; a < CEG_ENV_ADDED; a++) env[n++] = added[a];
    return env;
}

/* Waits for pid, the leader of its own process group; when it outlives the timeout, kills the whole group (the
 * launcher, Wine and steamservice.exe). True when it exited with status 0. */
static bool wait_for(pid_t pid) {
    for (int waited = 0; waited < g_run.timeout_ms; waited += CEG_POLL_MS) {
        int status = 0;
        pid_t done = waitpid(pid, &status, WNOHANG);
        if (done == pid) return WIFEXITED(status) && WEXITSTATUS(status) == 0;
        if (done < 0 && errno != EINTR) {
            gluon_log_warn("ceg: waiting for steamservice.exe failed: %s", strerror(errno));
            return false;
        }
        usleep(CEG_POLL_MS * 1000);
    }
    gluon_log_warn("ceg: steamservice.exe still running after %d ms, stopping it", g_run.timeout_ms);
    kill(-pid, SIGKILL);
    waitpid(pid, NULL, 0);
    return false;
}

/* The child gets no descriptor of Steam's but stdout and stderr (stdin is /dev/null), and its own process group. */
static int spawn(pid_t *pid, char *const argv[], char *const env[]) {
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attr;
    posix_spawn_file_actions_init(&actions);
    posix_spawnattr_init(&attr);
    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addinherit_np(&actions, STDOUT_FILENO);
    posix_spawn_file_actions_addinherit_np(&actions, STDERR_FILENO);
    posix_spawn_file_actions_addchdir_np(&actions, g_run.app_support);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP);
    posix_spawnattr_setpgroup(&attr, 0);
    int rc = posix_spawn(pid, argv[0], &actions, &attr, argv, env);
    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&actions);
    return rc;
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
    pid_t pid = 0;
    int rc = spawn(&pid, argv, env);
    free(env);
    if (rc != 0) {
        gluon_log_warn("ceg: could not start %s: %s", g_run.launcher, strerror(rc));
        return false;
    }
    return wait_for(pid);
}
