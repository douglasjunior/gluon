/*
 * Minimal Wine/mingw sample for a game that starts through a launcher, run as a game through the launcher's bridge
 * (scripts/smoke.sh). Usage: steam_launcher_chain_test.exe <result file>.
 *
 * Run like that it is the launcher: it starts itself as the game (`--game <result file>`) and exits at once, as the
 * Rebellion launcher of Sniper Elite 4 does after PLAY. The game waits for two seconds, which is longer than the bridge
 * needs to notice that the launcher is gone, then does what steam_api's SteamAPI_IsSteamRunning does: it reads
 * HKCU\Software\Valve\Steam\ActiveProcess\pid and checks that the process is alive. It writes "alive" or "dead" to the
 * result file, which scripts/smoke.sh reads after the run, and exits with 0 only when the process is alive. The
 * launcher's exit code is the one the run reports, so the result file is the only evidence of the game's outcome.
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>

#define GAME_FLAG "--game"
#define GAME_DELAY_MS 2000

static int fail(const char *what) {
    fprintf(stderr, "%s (error %lu)\n", what, GetLastError());
    return 1;
}

static int start_game(const char *self, const char *result) {
    char command[2 * MAX_PATH];
    STARTUPINFOA startup = {.cb = sizeof(startup)};
    PROCESS_INFORMATION game;
    snprintf(command, sizeof command, "\"%s\" " GAME_FLAG " \"%s\"", self, result);
    if (!CreateProcessA(NULL, command, NULL, NULL, FALSE, 0, NULL, NULL, &startup, &game))
        return fail("cannot start the game");
    CloseHandle(game.hThread);
    CloseHandle(game.hProcess);
    return 0;
}

/* Whether the process ActiveProcess\pid names is running. */
static int active_process_is_alive(void) {
    DWORD pid = 0, size = sizeof(pid);
    HANDLE process;
    int alive;
    if (RegGetValueA(HKEY_CURRENT_USER, "Software\\Valve\\Steam\\ActiveProcess", "pid", RRF_RT_REG_DWORD, NULL, &pid,
                     &size) != ERROR_SUCCESS)
        return 0;
    process = OpenProcess(SYNCHRONIZE, FALSE, pid);
    if (process == NULL) return 0;
    alive = WaitForSingleObject(process, 0) == WAIT_TIMEOUT;
    CloseHandle(process);
    return alive;
}

static int run_game(const char *result) {
    int alive;
    FILE *file;
    Sleep(GAME_DELAY_MS);
    alive = active_process_is_alive();
    file = fopen(result, "w");
    if (file == NULL) return fail("cannot write the result file");
    fputs(alive ? "alive\n" : "dead\n", file);
    fclose(file);
    return alive ? 0 : 1;
}

int main(int argc, char **argv) {
    char self[MAX_PATH];
    if (argc == 3 && strcmp(argv[1], GAME_FLAG) == 0) return run_game(argv[2]);
    if (argc != 2) {
        fprintf(stderr, "usage: steam_launcher_chain_test.exe <result file>\n");
        return 2;
    }
    if (GetModuleFileNameA(NULL, self, sizeof self) == 0) return fail("cannot find the sample");
    return start_game(self, argv[1]);
}
