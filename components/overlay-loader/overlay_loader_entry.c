/* The dylib Gluon inserts (DYLD_INSERT_LIBRARIES) into the game's process, whether or not the game uses Steamworks.
 * Everything the game starts inherits the insertion, among them Wine's own programs (explorer, conhost), which
 * gluon_overlay_load leaves alone. Nothing here is exported. */
#include "gluon_game_env.h"
#include "overlay_loader.h"

#include <crt_externs.h>
#include <stdlib.h>

/* Runs when dyld initializes the process, before Wine's main: the only way to be in the process before the game
 * starts. dlopen is allowed from an initializer once the loader's own dependencies (libSystem) are initialized, and
 * the overlay libraries are ordinary images. A failure is logged and the process starts without the overlay. Wine runs
 * a program as `<loader> <Windows program> <arguments...>`, so the program is argv[1]. */
__attribute__((constructor)) static void overlay_loader_start(void) {
    const GluonOverlayConfig config = {
        .libraries = getenv("STEAM_DYLD_INSERT_LIBRARIES"),
        .shim = getenv("GLUON_OVERLAY_SHIM"),
        .windows_game_directory = getenv(GLUON_GAME_DIRECTORY_VARIABLE),
        .unix_game_directory = getenv("STEAM_COMPAT_INSTALL_PATH"),
    };
    const char *program = *_NSGetArgc() > 1 ? (*_NSGetArgv())[1] : NULL;
    gluon_overlay_load(&config, program);
}
