/* Live-PID bridge for Steamworks: keeps HKCU\Software\Valve\Steam\ActiveProcess\pid pointing
 * at a real running Wine process while launching the target Windows game. It also hands the game, and only the game,
 * the libraries the launcher wants in its process (the Steam overlay's loader). */
#include "command_line.h"
#include "gluon_game_env.h"

#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>
#include <windows.h>
#include <winternl.h>

/* Wine turns a variable named "__CX_UNIX_<NAME>" in the environment of a process it starts into <NAME> in that
 * process's Unix environment, and only there (dlls/ntdll/unix/process.c, "Promote specially prefixed PE variables"):
 * it is how this process sets a Unix variable for the game and for what the game starts, and not for wineserver or the
 * services, which exist already. */
#define UNIX_VARIABLE_PREFIX L"__CX_UNIX_"
#define WIDE_(text)          L##text
#define WIDE(text)           WIDE_(text)
/* The launcher's variable (EnvKey.gameDyldInsertLibraries): what the game gets as DYLD_INSERT_LIBRARIES. */
#define LIBRARIES_VARIABLE L"GLUON_GAME_DYLD_INSERT_LIBRARIES"
/* Wine's own name for the game's install directory, which Steam gives the compatibility tool. */
#define INSTALL_PATH_VARIABLE L"STEAM_COMPAT_INSTALL_PATH"
#define UNIX_NAME_CAPACITY    64

/* The value of an environment variable of this process in a new buffer to free, or NULL: unset, empty or too big to
 * read. Only a variable that is set and cannot be used is reported. */
static wchar_t *read_variable(const wchar_t *name) {
    DWORD size = GetEnvironmentVariableW(name, NULL, 0);
    wchar_t *value;
    DWORD length;
    if (size == 0) return NULL;
    value = malloc(size * sizeof(wchar_t));
    if (value == NULL) {
        fprintf(stderr, "gluon_bridge: out of memory reading %ls\n", name);
        return NULL;
    }
    length = GetEnvironmentVariableW(name, value, size);
    if (length == 0 || length >= size) {
        fprintf(stderr, "gluon_bridge: %ls is empty or changed while it was read\n", name);
        free(value);
        return NULL;
    }
    return value;
}

/* The launcher decides which Steam client DLLs ActiveProcess names (ActiveProcessDlls: Valve's files in the prefix when
 * it placed them, else lsteamclient) and hands the Windows paths over in these variables (EnvKey.steamClientDll and
 * steamClientDll64). Steam DRM opens the files they name, and Wine's ntdll runs lsteamclient behind Valve's
 * (patches/wine-cx/steamclient-native-image.patch). */
#define CLIENT_DLL_VARIABLE   L"GLUON_STEAM_CLIENT_DLL"
#define CLIENT_DLL64_VARIABLE L"GLUON_STEAM_CLIENT_DLL64"

static void set_string(HKEY key, const wchar_t *name, const wchar_t *value) {
    RegSetValueExW(key, name, 0, REG_SZ, (const BYTE *)value, (DWORD)((wcslen(value) + 1) * sizeof(wchar_t)));
}

/* Writes the value `name` from the launcher's variable; a variable that is not set leaves the value as it is. */
static void set_string_from_variable(HKEY key, const wchar_t *name, const wchar_t *variable) {
    wchar_t *value = read_variable(variable);
    if (value == NULL) return;
    set_string(key, name, value);
    free(value);
}

static void write_active_process(void) {
    HKEY key = NULL;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\Valve\\Steam\\ActiveProcess", 0, NULL, 0, KEY_SET_VALUE, NULL,
                        &key, NULL) != ERROR_SUCCESS) {
        return;
    }
    DWORD pid = GetCurrentProcessId(), user = 1;
    RegSetValueExW(key, L"pid", 0, REG_DWORD, (const BYTE *)&pid, sizeof(pid));
    RegSetValueExW(key, L"ActiveUser", 0, REG_DWORD, (const BYTE *)&user, sizeof(user));
    set_string_from_variable(key, L"SteamClientDll64", CLIENT_DLL64_VARIABLE);
    set_string_from_variable(key, L"SteamClientDll", CLIENT_DLL_VARIABLE);
    set_string(key, L"Universe", L"Public");
    RegCloseKey(key);
}

/* Sets `name` to `value` in the Unix environment of the processes this one starts from now on. */
static bool set_unix_variable(const wchar_t *name, const wchar_t *value) {
    wchar_t promoted[UNIX_NAME_CAPACITY];
    if (swprintf(promoted, UNIX_NAME_CAPACITY, L"%ls%ls", UNIX_VARIABLE_PREFIX, name) < 0 ||
        !SetEnvironmentVariableW(promoted, value)) {
        fprintf(stderr, "gluon_bridge: cannot set %ls for the game (%lu)\n", name, GetLastError());
        return false;
    }
    return true;
}

/* The game's install directory as the Windows path Wine gives it (`S:\...` under the game drive, else `Z:\...`), or
 * NULL. wine_get_dos_file_name is Wine's own conversion of a Unix path, the one that names the programs it starts, so
 * the directory and the program's own name (the loader's comparison) are in the same form. */
static wchar_t *game_directory_windows_path(void) {
    typedef wchar_t *(__cdecl * dos_file_name_fn)(const char *);
    dos_file_name_fn to_dos =
        (dos_file_name_fn)(void *)GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "wine_get_dos_file_name");
    wchar_t *unix_path = read_variable(INSTALL_PATH_VARIABLE);
    char utf8[MAX_PATH * 4];
    wchar_t *dos = NULL;
    if (unix_path != NULL && to_dos != NULL &&
        WideCharToMultiByte(CP_UTF8, 0, unix_path, -1, utf8, sizeof utf8, NULL, NULL) > 0) {
        dos = to_dos(utf8);
    }
    free(unix_path);
    return dos;
}

/* Gives the game, and what it starts, the launcher's libraries (the Steam overlay's loader) and the directory that
 * tells the loader which of those processes are the game's. Without the directory the loader would act in Wine's
 * own programs too, so without it nothing is handed over. */
static void insert_libraries_into_game(void) {
    wchar_t *libraries = read_variable(LIBRARIES_VARIABLE);
    wchar_t *directory;
    if (libraries == NULL) return;
    directory = game_directory_windows_path();
    if (directory == NULL) {
        fprintf(stderr, "gluon_bridge: no game directory (%ls), the overlay is not loaded\n", INSTALL_PATH_VARIABLE);
    } else if (set_unix_variable(L"DYLD_INSERT_LIBRARIES", libraries)) {
        set_unix_variable(WIDE(GLUON_GAME_DIRECTORY_VARIABLE), directory);
    }
    HeapFree(GetProcessHeap(), 0, directory);
    free(libraries);
}

/* ProcessWineMakeProcessSystem, Wine's value of the information class (include/winternl.h of Wine; mingw does not name
 * it). It is part of Wine's ABI, not Windows', so 1000 is not a number to look up elsewhere. */
#define PROCESS_WINE_MAKE_PROCESS_SYSTEM ((PROCESSINFOCLASS)1000)

/* Makes this process a system process, which Wine leaves out of "the processes that keep the session alive", and
 * returns the event wineserver signals when the session ends, or NULL when Wine refuses.
 *
 * steam_api checks that the process ActiveProcess\pid names is alive (SteamAPI_IsSteamRunning), and many games start
 * through a launcher that starts the game and exits. Waiting only for the launcher would end this process, and with
 * it the pid, before the game starts. Proton's steam.exe does the same (steam_helper/steam.c). Proton's restart event
 * (PROTON_STEAM_EXE_RESTART_APP) is not part of this: nothing in Gluon signals it. What the event means, when it is
 * signalled and what it needs from wineserver: ADR 0054. */
static HANDLE make_process_system(void) {
    HANDLE session_over = NULL;
    NTSTATUS status = NtSetInformationProcess(GetCurrentProcess(), PROCESS_WINE_MAKE_PROCESS_SYSTEM, &session_over,
                                              sizeof(session_over));
    if (!NT_SUCCESS(status)) {
        fprintf(stderr, "gluon_bridge: cannot wait for the game's other processes (%08lx)\n", (unsigned long)status);
        return NULL;
    }
    return session_over;
}

/* Waits until the game is over: every other process of the prefix has exited, or only `child` has when Wine cannot
 * say (it is reported on stderr). */
static void wait_for_game(HANDLE child) {
    HANDLE session_over = make_process_system();
    if (session_over != NULL) {
        if (WaitForSingleObject(session_over, INFINITE) != WAIT_FAILED) {
            CloseHandle(session_over);
            return;
        }
        fprintf(stderr, "gluon_bridge: waiting for the game's other processes failed (%lu)\n", GetLastError());
        CloseHandle(session_over);
    }
    fprintf(stderr, "gluon_bridge: waiting for the process it started only\n");
    WaitForSingleObject(child, INFINITE);
}

int wmain(int argc, wchar_t **argv) {
    if (argc < 2) return 2;
    write_active_process();

    insert_libraries_into_game();

    wchar_t *cmd = gluon_command_line(argc - 1, (const wchar_t *const *)(argv + 1));
    if (!cmd) return 1;

    STARTUPINFOW si = {.cb = sizeof(si)};
    PROCESS_INFORMATION pi = {0};
    BOOL ok = CreateProcessW(NULL, cmd, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi);
    free(cmd);
    if (!ok) {
        fprintf(stderr, "gluon_bridge: CreateProcessW failed (%lu)\n", GetLastError());
        return 1;
    }
    wait_for_game(pi.hProcess);
    DWORD code = 0;
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return (int)code;
}
