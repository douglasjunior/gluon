/*
 * Long debug message sample. A message longer than the 1024 bytes of ntdll's debug buffer used to abort() the process;
 * on macOS dlerror() lists every path dyld tried, so a failed dlopen logged with ERR() could be that long. Writes one
 * 4000-byte line through ntdll's __wine_dbg_output, the function every ERR(), WARN() and TRACE() ends in, and prints
 * "debug_overflow: OK" when the process is still alive. The line comes out cut and ends in "...[truncated]".
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>

#define LINE_LENGTH 4000

typedef int(__cdecl *debug_output_fn)(const char *);

int main(void) {
    static char line[LINE_LENGTH + 2];
    debug_output_fn output = (debug_output_fn)(void *)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "__wine_dbg_output");

    if (!output) {
        printf("debug_overflow: FAIL ntdll has no __wine_dbg_output\n");
        return 1;
    }
    memset(line, 'x', LINE_LENGTH);
    line[LINE_LENGTH] = '\n';
    output(line);
    printf("debug_overflow: OK\n");
    return 0;
}
