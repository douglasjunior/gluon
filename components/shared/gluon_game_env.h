#ifndef GLUON_GAME_ENV_H
#define GLUON_GAME_ENV_H

/* Names that gluon_bridge.exe (Windows side) and the overlay loader (Unix side) share. */

/* The game's install directory as the Windows path Wine gives it, the form Wine names the game's programs in. The
 * bridge sets it for the game and what the game starts, so the loader can tell the game's programs from Wine's own. */
#define GLUON_GAME_DIRECTORY_VARIABLE "GLUON_GAME_DIRECTORY"

#endif
