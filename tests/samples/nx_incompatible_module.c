/*
 * A DLL without NX_COMPAT, like the legacy video, input and copy-protection DLLs of many 32-bit games. Loading it makes
 * Wine switch the whole process to "execute permission everywhere"; d3d11_placed_memory_test loads it late.
 */
#include <windows.h>

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, void *reserved)
{
    return TRUE;
}
