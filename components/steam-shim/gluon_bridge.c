/* Live-PID bridge for Steamworks: keeps HKCU\Software\Valve\Steam\ActiveProcess\pid pointing
 * at a real running Wine process while launching the target Windows game. */
#include "command_line.h"

#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>
#include <windows.h>

static void write_active_process(void) {
    HKEY key = NULL;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\Valve\\Steam\\ActiveProcess", 0, NULL, 0, KEY_SET_VALUE, NULL,
                        &key, NULL) != ERROR_SUCCESS)
        return;
    DWORD pid = GetCurrentProcessId(), user = 1;
    const wchar_t *dll64 = L"C:\\windows\\system32\\lsteamclient.dll";
    const wchar_t *dll32 = L"C:\\windows\\syswow64\\lsteamclient.dll";
    const wchar_t *univ = L"Public";
    RegSetValueExW(key, L"pid", 0, REG_DWORD, (const BYTE *)&pid, sizeof(pid));
    RegSetValueExW(key, L"ActiveUser", 0, REG_DWORD, (const BYTE *)&user, sizeof(user));
    RegSetValueExW(key, L"SteamClientDll64", 0, REG_SZ, (const BYTE *)dll64,
                   (DWORD)((wcslen(dll64) + 1) * sizeof(wchar_t)));
    RegSetValueExW(key, L"SteamClientDll", 0, REG_SZ, (const BYTE *)dll32,
                   (DWORD)((wcslen(dll32) + 1) * sizeof(wchar_t)));
    RegSetValueExW(key, L"Universe", 0, REG_SZ, (const BYTE *)univ, (DWORD)((wcslen(univ) + 1) * sizeof(wchar_t)));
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
