/*
 * Debugger environment sample. Shows the environment Wine gives the debugger it starts for a crashed program (the
 * AeDebug key), which must be the crashed program's own with WINEDEBUG emptied.
 *
 * Usage:
 *   debugger_env_test.exe crash <out file>          writes its environment to <out file>, then crashes with a null
 *                                                   write
 *   debugger_env_test.exe <out file> <pid> <event>  the AeDebug debugger: writes its environment to <out file> and
 *                                                   exits without attaching, so the crashed program ends
 * An environment is written one variable per line.
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>

static int write_environment(const char *path) {
    char *block = GetEnvironmentStringsA(), *var;
    FILE *out = fopen(path, "wb"); /* "\n" line ends, not "\r\n" */
    if (!block || !out) return 1;
    for (var = block; *var; var += strlen(var) + 1) fprintf(out, "%s\n", var);
    fclose(out);
    FreeEnvironmentStringsA(block);
    return 0;
}

static int crash(void) {
    volatile int *null_pointer = NULL;
    *null_pointer = 1;
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 3 && !strcmp(argv[1], "crash")) return write_environment(argv[2]) ? 1 : crash();
    if (argc == 4) return write_environment(argv[1]);
    fprintf(stderr, "usage: debugger_env_test.exe crash <out file> | <out file> <pid> <event>\n");
    return 2;
}
