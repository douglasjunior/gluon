/*
 * Minimal Wine/mingw sample for Gluon's Steam client DLL handling, run as a game through the launcher's bridge. Like
 * SteamStub and steam_api it reads the file that HKCU\Software\Valve\Steam\ActiveProcess names (SteamClientDll64, or
 * SteamClientDll for 32-bit) and loads that. Usage: steam_missing_iface_test.exe [expected file name]. It checks that:
 *  - the file ActiveProcess names has the expected name, when one is given (scripts/smoke.sh says which one the
 *    launcher must choose);
 *  - the module is that very file;
 *  - when the file is Valve's (the stand-in), the module is that image: its data and the export lsteamclient does not
 *    have are intact, and the ImageBase of its header is the file's although the loader had to move the image;
 *  - CreateInterface, which lsteamclient exports too, runs lsteamclient: the stand-in's own code would return non-NULL,
 *    but lsteamclient returns NULL for an unknown interface version and reports it once per process on stderr and in
 *    the status file (verified by scripts/smoke.sh), however many times it is asked.
 * When the expected name is lsteamclient.dll (no Valve file in the prefix) the image checks do not apply. A game's
 * stdout does not reach the log, so a failure is the exit status and a line on stderr.
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>

#ifdef _WIN64
#define VALUE_NAME "SteamClientDll64"
typedef IMAGE_NT_HEADERS64 NT_HEADERS;
#else
#define VALUE_NAME "SteamClientDll"
typedef IMAGE_NT_HEADERS32 NT_HEADERS;
#endif

typedef void *(__cdecl *fn_CreateInterface)(const char *name, int *return_code);

static int fail(const char *what) {
    fprintf(stderr, "%s (error %lu)\n", what, GetLastError());
    return 1;
}

static int names_file(const char *path, const char *file_name) {
    const char *name = strrchr(path, '\\');
    return _stricmp(name ? name + 1 : path, file_name) == 0;
}

/* The ImageBase the file at `path` has in its header, or 0. */
static ULONG_PTR file_image_base(const char *path) {
    BYTE header[4096];
    DWORD size = 0;
    ULONG_PTR base = 0;
    HANDLE file = CreateFileA(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (file == INVALID_HANDLE_VALUE) return 0;
    if (ReadFile(file, header, sizeof header, &size, NULL) && size == sizeof header) {
        LONG offset = ((IMAGE_DOS_HEADER *)header)->e_lfanew;
        if (offset > 0 && offset + sizeof(NT_HEADERS) <= sizeof header)
            base = (ULONG_PTR)((NT_HEADERS *)(header + offset))->OptionalHeader.ImageBase;
    }
    CloseHandle(file);
    return base;
}

static int check_native_image(HMODULE mod, const char *path) {
    volatile DWORD *marker = (volatile DWORD *)GetProcAddress(mod, "gluon_standin_marker");
    if (!marker || *marker != 0x53504c44) return fail("the module is not the stand-in image");
    int (*only)(void) = (int (*)(void))GetProcAddress(mod, "gluon_standin_only");
    if (!only || only() != 42) return fail("the image's own export does not run");

    ULONG_PTR in_file = file_image_base(path);
    ULONG_PTR in_header = (ULONG_PTR)((NT_HEADERS *)((BYTE *)mod + ((IMAGE_DOS_HEADER *)mod)->e_lfanew))
                              ->OptionalHeader.ImageBase;
    if (!in_file || in_header != in_file) return fail("the header's ImageBase is not the file's");
    /* The stand-in is linked at the sample's own base, so the loader has to relocate it; if it did not, the check
     * above proves nothing. */
    if ((ULONG_PTR)mod == in_file) return fail("the image was not relocated, the ImageBase check is vacuous");
    return 0;
}

int main(int argc, char **argv) {
    char path[MAX_PATH], module_path[MAX_PATH];
    DWORD size = sizeof path;
    if (RegGetValueA(HKEY_CURRENT_USER, "Software\\Valve\\Steam\\ActiveProcess", VALUE_NAME, RRF_RT_REG_SZ, NULL, path,
                     &size) != ERROR_SUCCESS)
        return fail("ActiveProcess\\" VALUE_NAME " is not readable");
    if (argc > 1 && !names_file(path, argv[1])) {
        fprintf(stderr, "ActiveProcess\\" VALUE_NAME " is %s, expected a file named %s\n", path, argv[1]);
        return 1;
    }

    HMODULE mod = LoadLibraryA(path);
    if (!mod) return fail("LoadLibraryA of the registry value failed");
    if (!GetModuleFileNameA(mod, module_path, sizeof module_path) || _stricmp(module_path, path) != 0)
        return fail("the loaded module is not the file the registry names");
    if (!names_file(path, "lsteamclient.dll") && check_native_image(mod, path)) return 1;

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
