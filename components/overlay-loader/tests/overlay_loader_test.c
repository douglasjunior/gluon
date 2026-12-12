#include "../overlay_loader.h"
#include "gluon_test.h"

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* argv: the stand-in overlay dylib, the stand-in shim dylib. Each test runs in its own process because the loader
 * works once per process; the test binary re-executes itself with the case name. */
static const char *g_overlay;
static const char *g_shim;
static char g_marker[1024];

static int count_lines(const char *needle) {
    FILE *file = fopen(g_marker, "r");
    char line[256];
    int count = 0;
    if (file == NULL) return 0;
    while (fgets(line, sizeof line, file) != NULL) {
        if (strstr(line, needle) != NULL) count++;
    }
    fclose(file);
    return count;
}

static void test_loads_the_list_then_the_shim_and_installs_it(void) {
    GLUON_ASSERT(gluon_overlay_load(g_overlay, g_shim) == 2);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
    GLUON_ASSERT(count_lines("shim loaded") == 1);
    GLUON_ASSERT(count_lines("shim installed") == 1);
}

/* lsteamclient forwards GameOverlayActivated_t to the shim by looking its entry point up in the global namespace, so
 * input blocking works only if the loader makes the shim visible there. */
static void test_the_shim_is_reachable_through_the_global_namespace(void) {
    GLUON_ASSERT(gluon_overlay_load(g_overlay, g_shim) == 2);
    void (*set_active)(int) = (void (*)(int))dlsym(RTLD_DEFAULT, "gluon_overlay_shim_set_active");
    GLUON_ASSERT(set_active != NULL);
    set_active(1);
    GLUON_ASSERT(count_lines("shim active") == 1);
}

static void test_a_second_call_in_the_same_process_does_nothing(void) {
    GLUON_ASSERT(gluon_overlay_load(g_overlay, g_shim) == 2);
    GLUON_ASSERT(gluon_overlay_load(g_overlay, g_shim) == 0);
    GLUON_ASSERT(count_lines("shim installed") == 1);
}

static void test_a_missing_library_is_skipped_and_the_rest_loads(void) {
    char list[2200];
    snprintf(list, sizeof list, "/nonexistent/one.dylib::%s", g_overlay);
    GLUON_ASSERT(gluon_overlay_load(list, g_shim) == 2);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
}

static void test_without_a_shim_the_overlay_still_loads_and_nothing_installs(void) {
    GLUON_ASSERT(gluon_overlay_load(g_overlay, NULL) == 1);
    GLUON_ASSERT(count_lines("overlay loaded") == 1);
    GLUON_ASSERT(count_lines("installed") == 0);
}

static void test_a_shim_already_in_the_list_is_not_loaded_twice(void) {
    char list[2200];
    snprintf(list, sizeof list, "%s:%s", g_overlay, g_shim);
    GLUON_ASSERT(gluon_overlay_load(list, g_shim) == 2);
    GLUON_ASSERT(count_lines("shim loaded") == 1);
    GLUON_ASSERT(count_lines("shim installed") == 1);
}

static void test_nothing_to_load_is_not_an_error(void) {
    GLUON_ASSERT(gluon_overlay_load(NULL, NULL) == 0);
    GLUON_ASSERT(gluon_overlay_load("", "") == 0);
}

/* Wine starts its own programs (explorer, conhost, ...) from its Windows directory, as children of the game, and they
 * inherit the game's DYLD_INSERT_LIBRARIES; only the game's own programs get the overlay. */
static void test_programs_in_wines_windows_directory_are_wines_own(void) {
    GLUON_ASSERT(gluon_overlay_is_wine_program("C:\\windows\\system32\\explorer.exe"));
    GLUON_ASSERT(gluon_overlay_is_wine_program("c:\\WINDOWS\\system32\\conhost.exe"));
    GLUON_ASSERT(gluon_overlay_is_wine_program("C:\\windows\\syswow64\\cmd.exe"));
}

static void test_the_games_programs_are_not_wines_own(void) {
    GLUON_ASSERT(!gluon_overlay_is_wine_program("/Users/me/steamapps/common/Game/game.exe"));
    GLUON_ASSERT(!gluon_overlay_is_wine_program("Z:\\Users\\me\\Game\\game.exe"));
    GLUON_ASSERT(!gluon_overlay_is_wine_program("C:\\Program Files\\Game\\game.exe"));
    GLUON_ASSERT(!gluon_overlay_is_wine_program("C:\\windowsfoo\\game.exe"));
    GLUON_ASSERT(!gluon_overlay_is_wine_program("game.exe"));
    GLUON_ASSERT(!gluon_overlay_is_wine_program(""));
    GLUON_ASSERT(!gluon_overlay_is_wine_program(NULL));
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
    {"nothing", test_nothing_to_load_is_not_an_error},
    {"wine_own", test_programs_in_wines_windows_directory_are_wines_own},
    {"game_programs", test_the_games_programs_are_not_wines_own},
};

int main(int argc, char **argv) {
    if (argc < 3) return 2;
    g_overlay = argv[1];
    g_shim = argv[2];
    if (argc == 4) { /* child: run one case */
        snprintf(g_marker, sizeof g_marker, "%s", getenv("GLUON_STANDIN_MARKER"));
        for (size_t i = 0; i < sizeof k_cases / sizeof k_cases[0]; i++) {
            if (strcmp(k_cases[i].name, argv[3]) == 0) {
                g_gluon_test_name = k_cases[i].name;
                k_cases[i].run();
                return 0;
            }
        }
        return 2;
    }
    for (size_t i = 0; i < sizeof k_cases / sizeof k_cases[0]; i++) {
        char marker[1024], command[4096];
        snprintf(marker, sizeof marker, "%s.%zu", argv[0], i);
        remove(marker);
        setenv("GLUON_STANDIN_MARKER", marker, 1);
        snprintf(command, sizeof command, "'%s' '%s' '%s' %s", argv[0], g_overlay, g_shim, k_cases[i].name);
        if (system(command) != 0) {
            fprintf(stderr, "FAIL %s\n", k_cases[i].name);
            return 1;
        }
        remove(marker);
        g_gluon_tests_run++;
    }
    printf("overlay_loader: %d tests passed\n", g_gluon_tests_run);
    return 0;
}
