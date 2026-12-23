/* Stands in for steam_osx and the Steam Helper: the enabler takes its role from the executable's path. With an
 * argument it loads that library, as steam_osx loads steamclient.dylib some time after its constructors ran. */
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>

int main(int argc, char **argv) {
    printf("%d\n", (int)getpid());
    return argc > 1 && !dlopen(argv[1], RTLD_NOW) ? 1 : 0;
}
