/* Live-PID bridge for Steamworks: keeps HKCU\Software\Valve\Steam\ActiveProcess\pid pointing
 * at a real running Wine process while launching the target Windows game. It also hands the game, and only the game,
 * the libraries the launcher wants in its process (the Steam overlay's loader). */
#include "command_line.h"
#include "unix_env.h"

#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>
#include <windows.h>

static void set_string(HKEY key, const wchar_t *name, const wchar_t *value) {
    RegSetValueExW(key, name, 0, REG_SZ, (const BYTE *)value, (DWORD)((wcslen(value) + 1) * sizeof(wchar_t)));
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
    set_string(key, L"SteamClientDll64", L"C:\\windows\\system32\\lsteamclient.dll");
    set_string(key, L"SteamClientDll", L"C:\\windows\\syswow64\\lsteamclient.dll");
    set_string(key, L"Universe", L"Public");
    RegCloseKey(key);
}

/* The launcher puts the DYLD_INSERT_LIBRARIES value for the game in GLUON_GAME_DYLD_INSERT_LIBRARIES. Setting it here,
 * after Wine started its own helpers and before it starts the game, keeps it out of wineserver and the services. */
static void insert_libraries_into_game(void) {
    wchar_t libraries[32768];
    DWORD length = GetEnvironmentVariableW(L"GLUON_GAME_DYLD_INSERT_LIBRARIES", libraries, ARRAYSIZE(libraries));
    wchar_t *name = gluon_unix_variable_name(L"DYLD_INSERT_LIBRARIES");
    if (length > 0 && length < ARRAYSIZE(libraries) && name) SetEnvironmentVariableW(name, libraries);
    free(name);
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
    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD code = 0;
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return (int)code;
}
