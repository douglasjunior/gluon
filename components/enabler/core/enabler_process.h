#ifndef GLUON_ENABLER_PROCESS_H
#define GLUON_ENABLER_PROCESS_H

#include <stdbool.h>

/* The names of Steam's macOS executables and what the enabler does in each process, in one place. */

typedef enum {
    ROLE_IGNORE = 0,
    ROLE_STEAM_LAUNCHER, /* /Applications/Steam.app's steam_osx, which starts the real client */
    ROLE_STEAM_OSX,      /* the client inside Steam.AppBundle, which loads steamclient.dylib */
    ROLE_STEAM_HELPER    /* the main Steam Helper (CEF), which loads the steamui scripts */
} EnablerProcessRole;

EnablerProcessRole enabler_classify_process(const char *exec_path, int argc, char *const argv[]);

/* steam_osx or Steam Helper: the processes that keep the enabler when they start each other. */
bool steam_path_is_client(const char *path);

/* Any executable that ships with Steam (inside Steam.app or Steam.AppBundle, or one of its helper names). */
bool steam_path_is_steam_binary(const char *path);

#endif
