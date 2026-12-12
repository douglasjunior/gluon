/*
 * Stand-in for Valve's steamclient.dll / steamclient64.dll, built for the native-image smoke check (the real files are
 * Valve's and never in this repository). Wine's loader must keep this image as the module and send the exports that
 * lsteamclient also has to lsteamclient, so CreateInterface here would give itself away by returning non-NULL.
 */
#include <windows.h>

#define STANDIN_MARKER 0x53504c44

/* Data in the image: it must still hold this value after the loader is done with the module. */
__declspec(dllexport) volatile DWORD gluon_standin_marker = STANDIN_MARKER;

/* Large enough (built without optimisation) for the loader's jump, which takes 7 bytes on i386 and 12 on x86-64. */
__declspec(dllexport) void *CreateInterface(const char *name, int *return_code) {
    if (return_code) *return_code = 1;
    gluon_standin_marker = STANDIN_MARKER;
    return (void *)name;
}

/* lsteamclient has no such export, so the loader must leave this one to the image. */
__declspec(dllexport) int gluon_standin_only(void) { return 42; }
