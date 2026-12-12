#ifndef GLUON_GAME_ENV_H
#define GLUON_GAME_ENV_H

/* Names that gluon_bridge.exe (Windows side) and the overlay loader (Unix side) share. */

/* The Windows form of the game's install directory (Z:\...\steamapps\common\<game>), as Wine names the game's
 * programs. The bridge sets it for the game and what the game starts, so the loader can tell the game's programs from
 * Wine's own. */
#define GLUON_GAME_DIRECTORY_VARIABLE "GLUON_GAME_DIRECTORY"

#endif
