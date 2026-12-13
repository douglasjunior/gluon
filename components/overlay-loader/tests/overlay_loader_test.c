#include "../overlay_loader.h"
#include "gluon_game_env.h"
#include "gluon_test.h"

#include <dlfcn.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

/* argv: the stand-in overlay dylib, the stand-in shim dylib, the loader dylib built for this machine and an empty
 * sample program. Each test runs in its own process because the loader works once per process: the test binary
 * spawns itself with the case name. The stand-ins append a line to the file in GLUON_STANDIN_MARKER each time they
 * load or install, naming the process; the loader's own log lines go to stderr, which a case redirects to a file when
 * it counts them. */
extern char **environ;

#define MAX_PATH_TEXT       1024
#define GAME_DIRECTORY      "Z:\\Users\\me\\steamapps\\common\\Game"
#define GAME_PROGRAM        GAME_DIRECTORY "\\game.exe"
#define UNIX_GAME_DIRECTORY "/Users/me/steamapps/common/Game"
#define UNIX_GAME_PROGRAM   UNIX_GAME_DIRECTORY "/game.exe"
#define EXPLORER_PROGRAM    "C:\\windows\\system32\\explorer.exe"

static const char *g_overlay;
static const char *g_shim;
static const char *g_loader;
static const char *g_sample;
static char g_marker[MAX_PATH_TEXT];
static char g_log[MAX_PATH_TEXT];

static int count_lines_in(const char *path, const char *needle) {
    FILE *file = fopen(path, "r");
    char line[512];
    int count = 0;
    if (file == NULL) return 0;
    while (fgets(line, sizeof line, file) != NULL) {
        if (strstr(line, needle) != NULL) count++;
    }
    fclose(file);
    return count;
}

static int count_lines(const char *needle) {
    return count_lines_in(g_marker, needle);
}

static int count_log_lines(const char *needle) {
    return count_lines_in(g_log, needle);
}

static void capture_log(void) {
    GLUON_ASSERT(freopen(g_log, "w", stderr) != NULL);
}

static GluonOverlayConfig game_config(void) {
    GluonOverlayConfig config = {.libraries = g_overlay,
                                 .shim = g_shim,
                                 .windows_game_directory = GAME_DIRECTORY,
                                 .unix_game_directory = UNIX_GAME_DIRECTORY};
    return config;
}

/* Runs `argv` with `environ` extended by the given variables; returns its exit status, or -1. */
static int run(char *const argv[], const char *const variables[]) {
    char *const *base = environ;
    size_t base_count = 0, extra_count = 0;
    while (base[base_count] != NULL) base_count++;
    while (variables[extra_count] != NULL) extra_count++;
    char **env = calloc(base_count + extra_count + 1, sizeof *env);
    pid_t pid;
    int status = -1;
    GLUON_ASSERT(env != NULL);
    memcpy(env, base, base_count * sizeof *env);
    for (size_t i = 0; i < extra_count; i++) env[base_count + i] = (char *)variables[i];
    if (posix_spawn(&pid, argv[0], NULL, NULL, argv, env) == 0 && waitpid(pid, &status, 0) == pid) {
        status = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
    }
    free(env);
    return status;
}

/* Runs the empty sample program as the Wine process of `program` with the real loader inserted, the way Gluon inserts
 * it, and `game_directory` (NULL for none) in its environment. */
static void run_inserted(const char *program, const char *game_directory) {
    char insert[MAX_PATH_TEXT], overlay[MAX_PATH_TEXT], shim[MAX_PATH_TEXT], directory[MAX_PATH_TEXT];
    const char *install_path = "STEAM_COMPAT_INSTALL_PATH=" UNIX_GAME_DIRECTORY;
    char *const argv[] = {(char *)g_sample, (char *)program, NULL};
    const char *variables[6];
    size_t count = 0;
    snprintf(insert, sizeof insert, "DYLD_INSERT_LIBRARIES=%s", g_loader);
    snprintf(overlay, sizeof overlay, "STEAM_DYLD_INSERT_LIBRARIES=%s", g_overlay);
    snprintf(shim, sizeof shim, "GLUON_OVERLAY_SHIM=%s", g_shim);
    variables[count++] = insert;
    variables[count++] = overlay;
    variables[count++] = shim;
    if (game_directory != NULL) {
        snprintf(directory, sizeof directory, "%s=%s", GLUON_GAME_DIRECTORY_VARIABLE, game_directory);
        variables[count++] = directory;
        variables[count++] = install_path;
    }
    variables[count] = NULL;
    GLUON_ASSERT(run(argv, variables) == 0);
}

static void test_loads_the_list_then_the_shim_and_installs_it(void) {
    GluonOverlayConfig config = game_config();
    gluon_overlay_load(&config, GAME_PROGRAM);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
    GLUON_ASSERT(count_lines("shim loaded") == 1);
    GLUON_ASSERT(count_lines("shim installed") == 1);
}

/* lsteamclient forwards GameOverlayActivated_t to the shim by looking its entry point up in the global namespace, so
 * input blocking works only if the loader makes the shim visible there. */
static void test_the_shim_is_reachable_through_the_global_namespace(void) {
    GluonOverlayConfig config = game_config();
    gluon_overlay_load(&config, GAME_PROGRAM);
    void (*set_active)(int) = (void (*)(int))dlsym(RTLD_DEFAULT, "gluon_overlay_shim_set_active");
    GLUON_ASSERT(set_active != NULL);
    set_active(1);
    GLUON_ASSERT(count_lines("shim active") == 1);
}

static void test_a_second_call_in_the_same_process_does_nothing(void) {
    GluonOverlayConfig config = game_config();
    gluon_overlay_load(&config, GAME_PROGRAM);
    gluon_overlay_load(&config, GAME_PROGRAM);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
    GLUON_ASSERT(count_lines("shim installed") == 1);
}

static void test_a_missing_library_is_skipped_and_the_rest_loads(void) {
    char list[2 * MAX_PATH_TEXT];
    snprintf(list, sizeof list, "/nonexistent/one.dylib::%s", g_overlay);
    GluonOverlayConfig config = game_config();
    config.libraries = list;
    gluon_overlay_load(&config, GAME_PROGRAM);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
    GLUON_ASSERT(count_lines("shim loaded") == 1);
}

static void test_without_a_shim_the_overlay_still_loads_and_nothing_installs(void) {
    GluonOverlayConfig config = game_config();
    config.shim = NULL;
    gluon_overlay_load(&config, GAME_PROGRAM);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
    GLUON_ASSERT(count_lines("installed") == 0);
}

static void test_a_shim_already_in_the_list_is_not_loaded_twice(void) {
    char list[2 * MAX_PATH_TEXT];
    snprintf(list, sizeof list, "%s:%s", g_overlay, g_shim);
    GluonOverlayConfig config = game_config();
    config.libraries = list;
    gluon_overlay_load(&config, GAME_PROGRAM);
    GLUON_ASSERT(count_lines("shim loaded") == 1);
    GLUON_ASSERT(count_lines("shim installed") == 1);
}

static void test_nothing_to_load_is_not_an_error_and_says_nothing(void) {
    GluonOverlayConfig config = {.libraries = "", .shim = NULL};
    capture_log();
    gluon_overlay_load(&config, GAME_PROGRAM);
    GLUON_ASSERT(count_lines("loaded") == 0);
    GLUON_ASSERT(count_log_lines("gluon:") == 0);
}

static void test_a_program_in_the_game_directory_gets_the_overlay(void) {
    GluonOverlayConfig config = game_config();
    gluon_overlay_load(&config, GAME_PROGRAM);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
}

/* A launcher in the game's folder starts the game's real executable from a subdirectory. */
static void test_a_program_deeper_in_the_game_directory_gets_the_overlay(void) {
    GluonOverlayConfig config = game_config();
    gluon_overlay_load(&config, GAME_DIRECTORY "\\bin\\x64\\game.exe");
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
}

static void test_a_program_outside_the_game_directory_gets_nothing(void) {
    GluonOverlayConfig config = game_config();
    gluon_overlay_load(&config, "Z:\\Users\\me\\steamapps\\common\\Other\\other.exe");
    GLUON_ASSERT(count_lines("loaded") == 0);
}

/* Wine names the game as it was started: Steam starts it by its Unix path, so argv[1] is a Unix path. */
static void test_the_game_started_by_its_unix_path_gets_the_overlay(void) {
    GluonOverlayConfig config = game_config();
    gluon_overlay_load(&config, UNIX_GAME_PROGRAM);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
    GLUON_ASSERT(count_lines("shim installed") == 1);
}

static void test_a_unix_path_outside_the_game_directory_gets_nothing_and_says_so_once(void) {
    GluonOverlayConfig config = game_config();
    capture_log();
    gluon_overlay_load(&config, "/Users/me/steamapps/common/Other/other.exe");
    gluon_overlay_load(&config, "/Users/me/steamapps/common/Other/other.exe");
    GLUON_ASSERT(count_lines("loaded") == 0);
    GLUON_ASSERT(count_log_lines("not inside the game directory") == 1);
    GLUON_ASSERT(count_log_lines("gluon:") == 1);
}

static void test_a_unix_install_path_is_enough_for_a_program_started_by_unix_path(void) {
    GluonOverlayConfig config = game_config();
    config.windows_game_directory = NULL;
    gluon_overlay_load(&config, UNIX_GAME_PROGRAM);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
}

static void test_a_windows_program_needs_the_windows_directory(void) {
    GluonOverlayConfig config = game_config();
    config.windows_game_directory = NULL;
    capture_log();
    gluon_overlay_load(&config, GAME_PROGRAM);
    GLUON_ASSERT(count_lines("loaded") == 0);
    GLUON_ASSERT(count_log_lines("not inside the game directory") == 1);
}

static void test_a_wine_program_gets_nothing(void) {
    GluonOverlayConfig config = game_config();
    gluon_overlay_load(&config, EXPLORER_PROGRAM);
    GLUON_ASSERT(count_lines("loaded") == 0);
}

static void test_without_a_game_directory_nothing_loads_and_one_line_says_so(void) {
    GluonOverlayConfig config = game_config();
    config.windows_game_directory = NULL;
    config.unix_game_directory = NULL;
    capture_log();
    gluon_overlay_load(&config, GAME_PROGRAM);
    gluon_overlay_load(&config, GAME_PROGRAM);
    GLUON_ASSERT(count_lines("loaded") == 0);
    GLUON_ASSERT(count_log_lines("no game directory") == 1);
    GLUON_ASSERT(count_log_lines("gluon:") == 1);
}

static void test_a_missing_program_gets_nothing(void) {
    GluonOverlayConfig config = game_config();
    gluon_overlay_load(&config, NULL);
    GLUON_ASSERT(count_lines("loaded") == 0);
}

static void test_a_path_is_inside_a_directory_by_whole_components_and_without_case(void) {
    GLUON_ASSERT(gluon_overlay_windows_path_is_inside(GAME_PROGRAM, GAME_DIRECTORY));
    GLUON_ASSERT(gluon_overlay_windows_path_is_inside(GAME_PROGRAM, GAME_DIRECTORY "\\"));
    GLUON_ASSERT(
        gluon_overlay_windows_path_is_inside("z:\\USERS\\me\\SteamApps\\common\\game\\Game.EXE", GAME_DIRECTORY));
    GLUON_ASSERT(
        gluon_overlay_windows_path_is_inside("Z:\\Users\\me\\steamapps\\common\\Game\\a\\b\\c.exe", GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_windows_path_is_inside(GAME_DIRECTORY "2\\game.exe", GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_windows_path_is_inside(GAME_DIRECTORY, GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_windows_path_is_inside(GAME_DIRECTORY "\\", GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_windows_path_is_inside("Z:\\Users\\me\\steamapps\\common", GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_windows_path_is_inside(EXPLORER_PROGRAM, GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_windows_path_is_inside("game.exe", GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_windows_path_is_inside("", GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_windows_path_is_inside(NULL, GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_windows_path_is_inside(GAME_PROGRAM, ""));
    GLUON_ASSERT(!gluon_overlay_windows_path_is_inside(GAME_PROGRAM, NULL));
}

/* The install path Steam passes can reach the game through a symlink (a library on another volume). */
static void test_a_unix_path_is_inside_a_directory_through_symlinks_and_by_whole_components(void) {
    char root[MAX_PATH_TEXT], real[MAX_PATH_TEXT], link[MAX_PATH_TEXT], program[MAX_PATH_TEXT], sibling[MAX_PATH_TEXT];
    snprintf(root, sizeof root, "%s.tree", g_marker);
    snprintf(real, sizeof real, "%s/Real", root);
    snprintf(link, sizeof link, "%s/Link", root);
    snprintf(program, sizeof program, "%s/game.exe", real);
    snprintf(sibling, sizeof sibling, "%s/Real2/game.exe", root);
    GLUON_ASSERT(mkdir(root, 0700) == 0 && mkdir(real, 0700) == 0);
    GLUON_ASSERT(symlink(real, link) == 0);
    FILE *file = fopen(program, "w");
    GLUON_ASSERT(file != NULL);
    fclose(file);
    GLUON_ASSERT(gluon_overlay_unix_path_is_inside(program, real));
    GLUON_ASSERT(gluon_overlay_unix_path_is_inside(program, link));
    GLUON_ASSERT(!gluon_overlay_unix_path_is_inside(sibling, real));
    GLUON_ASSERT(gluon_overlay_unix_path_is_inside(UNIX_GAME_PROGRAM, UNIX_GAME_DIRECTORY "/"));
    GLUON_ASSERT(!gluon_overlay_unix_path_is_inside(UNIX_GAME_DIRECTORY "2/game.exe", UNIX_GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_unix_path_is_inside("/users/me/steamapps/common/game/game.exe", UNIX_GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_unix_path_is_inside(UNIX_GAME_DIRECTORY, UNIX_GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_unix_path_is_inside(NULL, UNIX_GAME_DIRECTORY));
    GLUON_ASSERT(!gluon_overlay_unix_path_is_inside(program, ""));
    unlink(program);
    unlink(link);
    rmdir(real);
    rmdir(root);
}

/* The next three insert the real loader into a process, as Gluon does with DYLD_INSERT_LIBRARIES. */
static void test_an_inserted_loader_loads_in_the_games_program(void) {
    run_inserted(GAME_PROGRAM, GAME_DIRECTORY);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
    GLUON_ASSERT(count_lines("shim loaded") == 1);
    GLUON_ASSERT(count_lines("shim installed") == 1);
    GLUON_ASSERT(count_lines("program=sample_process") == 3);
}

/* Steam starts the game by its Unix path; the loader finds the install path in the environment it inherits. */
static void test_an_inserted_loader_loads_in_a_game_started_by_unix_path(void) {
    run_inserted(UNIX_GAME_PROGRAM, GAME_DIRECTORY);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
    GLUON_ASSERT(count_lines("shim installed") == 1);
}

static void test_an_inserted_loader_does_nothing_in_a_wine_program(void) {
    run_inserted(EXPLORER_PROGRAM, GAME_DIRECTORY);
    GLUON_ASSERT(count_lines("loaded") == 0);
}

static void test_an_inserted_loader_without_a_game_directory_does_nothing_and_logs_once(void) {
    capture_log();
    run_inserted(GAME_PROGRAM, NULL);
    GLUON_ASSERT(count_lines("loaded") == 0);
    GLUON_ASSERT(count_log_lines("no game directory") == 1);
}

typedef struct {
    const char *name;
    void (*run)(void);
} Case;

static const Case k_cases[] = {
    {"list_then_shim", test_loads_the_list_then_the_shim_and_installs_it},
    {"global_namespace", test_the_shim_is_reachable_through_the_global_namespace},
    {"second_call", test_a_second_call_in_the_same_process_does_nothing},
    {"missing_library", test_a_missing_library_is_skipped_and_the_rest_loads},
    {"no_shim", test_without_a_shim_the_overlay_still_loads_and_nothing_installs},
    {"shim_in_list", test_a_shim_already_in_the_list_is_not_loaded_twice},
    {"nothing", test_nothing_to_load_is_not_an_error_and_says_nothing},
    {"game_program", test_a_program_in_the_game_directory_gets_the_overlay},
    {"launcher_child", test_a_program_deeper_in_the_game_directory_gets_the_overlay},
    {"outside_program", test_a_program_outside_the_game_directory_gets_nothing},
    {"unix_game_program", test_the_game_started_by_its_unix_path_gets_the_overlay},
    {"unix_outside_program", test_a_unix_path_outside_the_game_directory_gets_nothing_and_says_so_once},
    {"unix_directory_only", test_a_unix_install_path_is_enough_for_a_program_started_by_unix_path},
    {"windows_needs_windows_directory", test_a_windows_program_needs_the_windows_directory},
    {"unix_path_inside", test_a_unix_path_is_inside_a_directory_through_symlinks_and_by_whole_components},
    {"wine_program", test_a_wine_program_gets_nothing},
    {"no_game_directory", test_without_a_game_directory_nothing_loads_and_one_line_says_so},
    {"no_program", test_a_missing_program_gets_nothing},
    {"path_inside", test_a_path_is_inside_a_directory_by_whole_components_and_without_case},
    {"inserted_game", test_an_inserted_loader_loads_in_the_games_program},
    {"inserted_unix_game", test_an_inserted_loader_loads_in_a_game_started_by_unix_path},
    {"inserted_wine", test_an_inserted_loader_does_nothing_in_a_wine_program},
    {"inserted_no_directory", test_an_inserted_loader_without_a_game_directory_does_nothing_and_logs_once},
};

static int run_case_in_this_process(const char *name) {
    const char *marker = getenv("GLUON_STANDIN_MARKER");
    if (marker == NULL) return 2;
    snprintf(g_marker, sizeof g_marker, "%s", marker);
    snprintf(g_log, sizeof g_log, "%s.log", marker);
    for (size_t i = 0; i < sizeof k_cases / sizeof k_cases[0]; i++) {
        if (strcmp(k_cases[i].name, name) == 0) {
            g_gluon_test_name = k_cases[i].name;
            k_cases[i].run();
            return 0;
        }
    }
    return 2;
}

/* Spawns this binary for each case, with a fresh marker file in a directory of its own (two runs never share files),
 * and fails with the case's name. */
static int run_every_case(const char *self) {
    char directory[MAX_PATH_TEXT];
    const char *temporary = getenv("TMPDIR");
    int status = 0;

    snprintf(directory, sizeof directory, "%s/overlay_loader_test.XXXXXX", temporary != NULL ? temporary : "/tmp");
    if (mkdtemp(directory) == NULL) return 2;
    for (size_t i = 0; i < sizeof k_cases / sizeof k_cases[0]; i++) {
        char marker[MAX_PATH_TEXT], log[MAX_PATH_TEXT], variable[MAX_PATH_TEXT + 32];
        char *const argv[] = {(char *)self,
                              (char *)g_overlay,
                              (char *)g_shim,
                              (char *)g_loader,
                              (char *)g_sample,
                              (char *)k_cases[i].name,
                              NULL};
        snprintf(marker, sizeof marker, "%s/marker.%zu", directory, i);
        snprintf(log, sizeof log, "%s.log", marker);
        snprintf(variable, sizeof variable, "GLUON_STANDIN_MARKER=%s", marker);
        remove(marker);
        remove(log);
        const char *const variables[] = {variable, NULL};
        if (run(argv, variables) != 0) {
            fprintf(stderr, "FAIL %s\n", k_cases[i].name);
            status = 1;
            break;
        }
        remove(marker);
        remove(log);
        g_gluon_tests_run++;
    }
    if (status == 0) printf("overlay_loader: %d tests passed\n", g_gluon_tests_run);
    rmdir(directory);
    return status;
}

int main(int argc, char **argv) {
    if (argc < 5) return 2;
    g_overlay = argv[1];
    g_shim = argv[2];
    g_loader = argv[3];
    g_sample = argv[4];
    return argc == 6 ? run_case_in_this_process(argv[5]) : run_every_case(argv[0]);
}
