/*
 * Module path sample. Prints the Windows path the process was started from, which is what a game sees as its own
 * location: under the game drive (ADR 0053) it begins with "S:\steamapps\", without it with "Z:\Users\...".
 */
#include <windows.h>
#include <stdio.h>

int main(void) {
    wchar_t path[MAX_PATH];

    if (!GetModuleFileNameW(NULL, path, MAX_PATH)) {
        printf("module_path: FAIL %lu\n", GetLastError());
        return 1;
    }
    printf("module_path: %ls\n", path);
    return 0;
}
