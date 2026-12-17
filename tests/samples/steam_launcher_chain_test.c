/*
 * Minimal Wine/mingw sample for a game that starts through a launcher, run as a game through the launcher's bridge
 * (scripts/smoke.sh). Usage: steam_launcher_chain_test.exe <result file>.
 *
 * Run like that it is the launcher: it starts itself as the game (`--game <result file> <launcher pid>`) and exits at
 * once with LAUNCHER_EXIT_CODE, as the Rebellion launcher of Sniper Elite 4 does after PLAY. The game waits until the
 * launcher has exited, so that the order is fixed, and then does what steam_api's SteamAPI_IsSteamRunning does: it
 * reads HKCU\Software\Valve\Steam\ActiveProcess\pid and checks that the process is alive. A bridge that waits only for the
 * launcher ends within moments of it, so the game keeps watching that process for OBSERVE_MS: a process that is still
 * running after that is one that waits for the game. The game writes "alive" or "dead" to the result file, which
 * scripts/smoke.sh reads after the run, and exits with 0 only when the process is alive. The run reports the
 * launcher's exit code (which smoke.sh also checks), so the result file is the only evidence of the game's outcome.
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define GAME_FLAG "--game"
/* Reported by the run (the bridge returns the exit code of the process it started), which scripts/smoke.sh checks. */
#define LAUNCHER_EXIT_CODE 42
/* How long the game waits for the launcher to exit before it gives up (the launcher exits at once). */
#define LAUNCHER_WAIT_MS 30000
/* How long the process ActiveProcess names must stay alive after the launcher exited to count as alive. */
#define OBSERVE_MS 1000

static int fail(const char *what) {
    fprintf(stderr, "%s (error %lu)\n", what, GetLastError());
    return 1;
}

static int start_game(const char *self, const char *result) {
    char command[2 * MAX_PATH + 32];
    STARTUPINFOA startup = {.cb = sizeof(startup)};
    PROCESS_INFORMATION game;
    snprintf(command, sizeof command, "\"%s\" " GAME_FLAG " \"%s\" %lu", self, result, GetCurrentProcessId());
    if (!CreateProcessA(NULL, command, NULL, NULL, FALSE, 0, NULL, NULL, &startup, &game))
        return fail("cannot start the game");
    CloseHandle(game.hThread);
    CloseHandle(game.hProcess);
    return LAUNCHER_EXIT_CODE;
}

/* Waits until the process `pid` has exited; 0 when it did not within LAUNCHER_WAIT_MS or cannot be opened. */
static int wait_for_exit(DWORD pid) {
    HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, pid);
    int exited;
    if (process == NULL) return 0;
    exited = WaitForSingleObject(process, LAUNCHER_WAIT_MS) == WAIT_OBJECT_0;
    CloseHandle(process);
    return exited;
}

/* Whether the process ActiveProcess\pid names is running and stays so for OBSERVE_MS. */
static int active_process_is_alive(void) {
    DWORD pid = 0, size = sizeof(pid);
    HANDLE process;
    int alive;
    if (RegGetValueA(HKEY_CURRENT_USER, "Software\\Valve\\Steam\\ActiveProcess", "pid", RRF_RT_REG_DWORD, NULL, &pid,
                     &size) != ERROR_SUCCESS)
        return 0;
    process = OpenProcess(SYNCHRONIZE, FALSE, pid);
    if (process == NULL) return 0;
    alive = WaitForSingleObject(process, OBSERVE_MS) == WAIT_TIMEOUT;
    CloseHandle(process);
    return alive;
}

static int run_game(const char *result, DWORD launcher_pid) {
    int alive;
    FILE *file;
    if (!wait_for_exit(launcher_pid)) return fail("the launcher did not exit");
    alive = active_process_is_alive();
    file = fopen(result, "w");
    if (file == NULL) return fail("cannot write the result file");
    fputs(alive ? "alive\n" : "dead\n", file);
    fclose(file);
    return alive ? 0 : 1;
}

int main(int argc, char **argv) {
    char self[MAX_PATH];
    if (argc == 4 && strcmp(argv[1], GAME_FLAG) == 0) return run_game(argv[2], (DWORD)strtoul(argv[3], NULL, 10));
    if (argc != 2) {
        fprintf(stderr, "usage: steam_launcher_chain_test.exe <result file>\n");
        return 2;
    }
    if (GetModuleFileNameA(NULL, self, sizeof self) == 0) return fail("cannot find the sample");
    return start_game(self, argv[1]);
}
