/* The dylib Gluon inserts (DYLD_INSERT_LIBRARIES) into the game's process, whether or not the game uses Steamworks:
 * once the process starts it loads what Steam passed in STEAM_DYLD_INSERT_LIBRARIES and Gluon's shim. Everything the
 * game starts inherits the variable, so Wine's own programs (explorer, conhost) are skipped. Nothing else runs here,
 * and nothing is exported. */
#include "overlay_loader.h"

#include <crt_externs.h>
#include <stdlib.h>

__attribute__((constructor)) static void overlay_loader_start(void) {
    /* Wine runs a program as `<loader> <Windows program> <arguments...>`. */
    if (*_NSGetArgc() > 1 && gluon_overlay_is_wine_program((*_NSGetArgv())[1])) return;
    gluon_overlay_load(getenv("STEAM_DYLD_INSERT_LIBRARIES"), getenv("GLUON_OVERLAY_SHIM"));
}
