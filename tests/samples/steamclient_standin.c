/*
 * Stand-in for Valve's steamclient.dll / steamclient64.dll, built for the native-image smoke check (the real files are
 * Valve's and never in this repository). Wine's loader must keep this image as the module and send the exports that
 * lsteamclient also has to lsteamclient, so CreateInterface here would give itself away by returning non-NULL.
 */
#include <windows.h>

#define STANDIN_MARKER 0x53504c44

/* Data in the image: it must still hold this value after the loader is done with the module. */
__declspec(dllexport) volatile DWORD gluon_standin_marker = STANDIN_MARKER;

/* The loader overwrites the start of each export it redirects with a jump (7 bytes on i386, 12 on x86-64), so the
 * function must be that long whatever the optimisation level: it is not inlined and ends in 16 bytes of padding. */
__declspec(dllexport) __attribute__((noinline)) void *CreateInterface(const char *name, int *return_code) {
    if (return_code) *return_code = 1;
    gluon_standin_marker = STANDIN_MARKER;
    __asm__ volatile(".rept 16\n\tnop\n\t.endr");
    return (void *)name;
}

/* lsteamclient has no such export, so the loader must leave this one to the image. */
__declspec(dllexport) int gluon_standin_only(void) { return 42; }
