/*
 * Minimal Wine/mingw sample for Gluon's Steam client DLL handling. It loads the stand-in for Valve's steamclient DLL
 * from the prefix's Steam folder, the way a game loads the file ActiveProcess names, and checks that:
 *  - the module is that image (its data and the export lsteamclient does not have are intact),
 *  - CreateInterface, which lsteamclient exports too, runs lsteamclient: the stand-in's own code would return non-NULL,
 *    but lsteamclient returns NULL for an unknown interface version and reports it once per process on stderr and in
 *    the status file (verified by scripts/smoke.sh), however many times it is asked.
 */
#include <windows.h>
#include <stdio.h>

#ifdef _WIN64
#define STEAMCLIENT_PATH "C:\\Program Files (x86)\\Steam\\steamclient64.dll"
#else
#define STEAMCLIENT_PATH "C:\\Program Files (x86)\\Steam\\steamclient.dll"
#endif

typedef void *(__cdecl *fn_CreateInterface)(const char *name, int *return_code);

static int fail(const char *what) {
    fprintf(stderr, "%s (error %lu)\n", what, GetLastError());
    return 1;
}

int main(void) {
    HMODULE mod = LoadLibraryA(STEAMCLIENT_PATH);
    if (!mod) return fail("LoadLibraryA(" STEAMCLIENT_PATH ") failed");

    volatile DWORD *marker = (volatile DWORD *)GetProcAddress(mod, "gluon_standin_marker");
    if (!marker || *marker != 0x53504c44) return fail("the module is not the stand-in image");
    int (*only)(void) = (int (*)(void))GetProcAddress(mod, "gluon_standin_only");
    if (!only || only() != 42) return fail("the image's own export does not run");

    fn_CreateInterface create_iface = (fn_CreateInterface)GetProcAddress(mod, "CreateInterface");
    if (!create_iface) return fail("GetProcAddress(CreateInterface) failed");
    int rc = 0;
    if (create_iface("SteamGluonMissingTest999", &rc) != NULL) {
        fprintf(stderr, "unexpected non-NULL interface\n");
        return 1;
    }
    /* Second call in the same process should be deduplicated by lsteamclient. */
    create_iface("SteamGluonMissingTest999", &rc);
    return 0;
}
