/* The dylib Gluon inserts (DYLD_INSERT_LIBRARIES) into the game's process, whether or not the game uses Steamworks:
 * once the process starts it loads what Steam passed in STEAM_DYLD_INSERT_LIBRARIES and Gluon's shim. Nothing else
 * runs here, and nothing is exported. */
#include "overlay_loader.h"

#include <stdlib.h>

__attribute__((constructor)) static void overlay_loader_start(void) {
    gluon_overlay_load(getenv("STEAM_DYLD_INSERT_LIBRARIES"), getenv("GLUON_OVERLAY_SHIM"));
}
