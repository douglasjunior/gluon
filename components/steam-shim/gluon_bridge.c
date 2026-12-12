/* Live-PID bridge for Steamworks: keeps HKCU\Software\Valve\Steam\ActiveProcess\pid pointing
 * at a real running Wine process while launching the target Windows game. */
#include "command_line.h"

#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>
#include <windows.h>

/* Valve's steamclient DLLs, which the launcher copies into the prefix's Steam folder (LegacyCompat). Steam DRM opens
 * the files ActiveProcess names, and Wine's ntdll runs lsteamclient behind them
 * (patches/wine-cx/steamclient-native-image.patch). */
#define STEAM_CLIENT_DLL64 L"C:\\Program Files (x86)\\Steam\\steamclient64.dll"
#define STEAM_CLIENT_DLL   L"C:\\Program Files (x86)\\Steam\\steamclient.dll"
/* Setup fetches Valve's files from the network; without them games that do not check the DLL still get lsteamclient. */
#define LSTEAMCLIENT_DLL64 L"C:\\windows\\system32\\lsteamclient.dll"
#define LSTEAMCLIENT_DLL   L"C:\\windows\\syswow64\\lsteamclient.dll"

static const wchar_t *client_dll(const wchar_t *valve, const wchar_t *fallback) {
    return GetFileAttributesW(valve) == INVALID_FILE_ATTRIBUTES ? fallback : valve;
}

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
    set_string(key, L"SteamClientDll64", client_dll(STEAM_CLIENT_DLL64, LSTEAMCLIENT_DLL64));
    set_string(key, L"SteamClientDll", client_dll(STEAM_CLIENT_DLL, LSTEAMCLIENT_DLL));
    set_string(key, L"Universe", L"Public");
    RegCloseKey(key);
}

int wmain(int argc, wchar_t **argv) {
    if (argc < 2) return 2;
    write_active_process();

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
