/*
 * Long debug message sample. Wine logs a failed load of the Vulkan loader with ERR(), and on macOS dlerror() lists every
 * path dyld tried, which with a long DYLD_FALLBACK_LIBRARY_PATH is more than the 1024 bytes of ntdll's debug buffer.
 * Wine used to abort() the process on such a message. Calls into the Vulkan loader, which makes win32u try (and, in a
 * runtime without a Vulkan driver, fail) to load it, and prints "debug_overflow: OK" when the process is still alive.
 * Run it with WINEDEBUG=err+all and a long DYLD_FALLBACK_LIBRARY_PATH.
 */
#include <windows.h>
#include <stdio.h>

typedef LONG(WINAPI *enumerate_extensions_fn)(const char *, UINT *, void *);

int main(void) {
    HMODULE loader = LoadLibraryA("vulkan-1.dll");
    enumerate_extensions_fn enumerate;
    UINT count = 0;
    LONG result = -1;

    enumerate = loader ? (enumerate_extensions_fn)GetProcAddress(loader, "vkEnumerateInstanceExtensionProperties")
                       : NULL;
    if (enumerate) result = enumerate(NULL, &count, NULL);
    printf("debug_overflow: OK (vkEnumerateInstanceExtensionProperties returned %ld)\n", (long)result);
    return 0;
}
