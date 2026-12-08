/*
 * Minimal Wine/mingw sample that loads steamclient64.dll and requests a non-existent
 * Steamworks interface version twice, verifying lsteamclient's missing-interface
 * stderr and JSONL reporting (and once-per-process deduplication).
 */
#include <windows.h>
#include <stdio.h>

typedef void *(__cdecl *fn_CreateInterface)(const char *name, int *return_code);

int main(void) {
    HMODULE mod = LoadLibraryA("steamclient64.dll");
    if (!mod) {
        fprintf(stderr, "LoadLibraryA(steamclient64.dll) failed: %lu\n", GetLastError());
        return 1;
    }
    fn_CreateInterface create_iface = (fn_CreateInterface)GetProcAddress(mod, "CreateInterface");
    if (!create_iface) {
        fprintf(stderr, "GetProcAddress(CreateInterface) failed: %lu\n", GetLastError());
        return 1;
    }

    int rc = 0;
    void *iface = create_iface("SteamGluonMissingTest999", &rc);
    if (iface != NULL) {
        fprintf(stderr, "unexpected non-NULL interface\n");
        return 1;
    }
    /* Second call in the same process should be deduplicated by lsteamclient. */
    create_iface("SteamGluonMissingTest999", &rc);
    return 0;
}
