/* Loads the enabler into stand-ins for Steam's processes and checks what its constructor does before steam_osx loads
 * steamclient.dylib, the order the unit tests cannot see. Everything it writes is under GLUON_TEST_TMP. */
#include "core/enabler_io.h"
#include "gluon_test.h"
#include "locator/anchor_db.h"
#include "locator/macho_identity.h"

#include <spawn.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define ROOT_DIR    GLUON_TEST_TMP "/load"
#define CONTENTS    ROOT_DIR "/Steam.AppBundle/Steam/Contents/MacOS"
#define STEAM_OSX   CONTENTS "/steam_osx"
#define HELPER      CONTENTS "/Steam Helper"
#define STEAMCLIENT CONTENTS "/steamclient.dylib"
#define RECORD      ROOT_DIR "/steam-crash-guard"
#define STATUS      ROOT_DIR "/steam-status.jsonl"
#define ENABLER     GLUON_TEST_TMP "/load-enabler.dylib"

enum { DEAD_PID = 99999999, READ_BYTES = 64 * 1024 };

static char g_uuid[MACHO_UUID_TEXT_BYTES], g_enabler_uuid[MACHO_UUID_TEXT_BYTES];
/* The shipped anchor file, whose build is the one the enabler records: replacing it needs no change here. */
static AnchorDB g_reference;
static char g_text[READ_BYTES];

static void uuid_of(const char *path, char out[MACHO_UUID_TEXT_BYTES]) {
    MachoUuid uuid;
    GLUON_ASSERT(macho_file_arm64_uuid(path, &uuid));
    macho_uuid_format(&uuid, out);
}

static const char *read_text(const char *path) {
    size_t len = 0;
    char *text = enabler_read_file_bounded(path, sizeof(g_text) - 1, &len);
    snprintf(g_text, sizeof(g_text), "%s", text ? text : "");
    free(text);
    return g_text;
}

/* Runs exe with the enabler and returns its pid. */
static unsigned run(const char *exe, const char *library) {
    static char inject[] = "DYLD_INSERT_LIBRARIES=" ENABLER;
    static char support[] = "GLUON_APP_SUPPORT=" ROOT_DIR;
    static char anchors[] = "GLUON_ENABLER_ANCHORS_DIR=" GLUON_ENABLER_DIR "/anchors";
    char *env[] = {inject, support, anchors, NULL};
    char *argv[] = {(char *)exe, (char *)library, NULL};
    int out[2];
    GLUON_ASSERT(pipe(out) == 0);
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, out[1], STDOUT_FILENO);
    pid_t pid;
    GLUON_ASSERT(posix_spawn(&pid, exe, &actions, NULL, argv, env) == 0);
    posix_spawn_file_actions_destroy(&actions);
    close(out[1]);
    int status = 0;
    GLUON_ASSERT(waitpid(pid, &status, 0) == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0);
    close(out[0]);
    return (unsigned)pid;
}

/* A record for the stand-ins' build: crashes so far, and the attempt not judged yet. */
static void seed_record(unsigned crashes, unsigned pid) {
    FILE *f = fopen(RECORD, "w");
    GLUON_ASSERT(f != NULL);
    fprintf(f, "gluon-crash-guard 1\n%s %s %s %u %u %u\n", g_uuid, g_reference.steam_build, g_enabler_uuid, crashes,
            pid, pid ? 1000000U : 0U);
    fclose(f);
}

static void expect_record(unsigned crashes, unsigned pid) {
    char expected[256];
    snprintf(expected, sizeof(expected), "%s %s %s %u %u ", g_uuid, g_reference.steam_build, g_enabler_uuid, crashes,
             pid);
    GLUON_ASSERT(strstr(read_text(RECORD), expected) != NULL);
}

/* steam_osx decides before it can start a helper: it judges the last attempt without steamclient.dylib loaded, and a
 * process that exits without hooking leaves no attempt of its own. */
static void test_steam_osx_decides_in_its_constructor(void) {
    seed_record(1, DEAD_PID);
    run(STEAM_OSX, NULL);
    expect_record(0, 0);
}

static void test_loading_steamclient_records_the_attempt(void) {
    seed_record(1, 0);
    unsigned pid = run(STEAM_OSX, STEAMCLIENT);
    expect_record(1, pid);
}

static void test_the_helper_follows_a_refusal(void) {
    seed_record(2, 0);
    unlink(STATUS);
    run(HELPER, NULL);
    const char *status = read_text(STATUS);
    GLUON_ASSERT(strstr(status, "\"webpatch\"") && strstr(status, "\"failed\"") && strstr(status, "crashed twice"));
    GLUON_ASSERT(!strstr(status, "\"pending\""));
}

int main(void) {
    GLUON_ASSERT(anchor_db_load_reference(GLUON_ENABLER_DIR "/anchors", &g_reference, NULL, 0));
    uuid_of(STEAMCLIENT, g_uuid);
    uuid_of(ENABLER, g_enabler_uuid);
    GLUON_RUN_TEST(test_steam_osx_decides_in_its_constructor);
    GLUON_RUN_TEST(test_loading_steamclient_records_the_attempt);
    GLUON_RUN_TEST(test_the_helper_follows_a_refusal);
    printf("enabler load tests: %d passed\n", g_gluon_tests_run);
    return 0;
}
