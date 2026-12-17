/*
 * Module path sample. Prints the Windows path the process was started from, which is what a game sees as its own
 * location: under the game drive (ADR 0053) it begins with "S:\steamapps\", without it with "Z:\Users\...". The path
 * is printed as UTF-8, so a check can match a folder name outside ASCII byte for byte.
 */
#include <windows.h>
#include <stdio.h>

int main(void) {
    wchar_t path[MAX_PATH];
    char utf8[MAX_PATH * 4];

    if (!GetModuleFileNameW(NULL, path, MAX_PATH) ||
        !WideCharToMultiByte(CP_UTF8, 0, path, -1, utf8, sizeof(utf8), NULL, NULL)) {
        printf("module_path: FAIL %lu\n", GetLastError());
        return 1;
    }
    printf("module_path: %s\n", utf8);
    return 0;
}
