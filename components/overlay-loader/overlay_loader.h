#ifndef GLUON_OVERLAY_LOADER_H
#define GLUON_OVERLAY_LOADER_H

#include <stdbool.h>

/* What to load and where. Strings are borrowed for the call. NULL and "" mean "none". */
typedef struct {
    /* The libraries Steam passed in STEAM_DYLD_INSERT_LIBRARIES, a colon-separated list. */
    const char *libraries;
    /* Gluon's overlay shim: a path, or none. */
    const char *shim;
    /* The game's install directory as a Windows path (GLUON_GAME_DIRECTORY_VARIABLE), for programs Wine names by a
     * Windows path. */
    const char *windows_game_directory;
    /* The same directory as a Unix path (STEAM_COMPAT_INSTALL_PATH), for programs Wine names by a Unix path. */
    const char *unix_game_directory;
} GluonOverlayConfig;

/* Loads Steam's overlay and Gluon's shim into the calling process when `program`, the program the process runs (argv[1]
 * of a Wine process), is inside the game's install directory; Wine's own programs and everything else are left alone,
 * with one line saying so. A program is named the way it was started: a Windows path (C:\...) or a Unix path (/...),
 * and is compared with the directory in the same form. What it loads, in which order and why:
 * docs/STEAM-INTEGRATION-SPEC.md, "Overlay loading". Works once per process. A failure is logged and skipped so a game
 * never stops over its overlay; without a game directory nothing is loaded and one line says so. */
void gluon_overlay_load(const GluonOverlayConfig *config, const char *program);

/* True when `program` is a file under `directory`, both Windows paths: the comparison ignores case (Windows paths are
 * case-insensitive) and matches whole path components, so "...\Game2\a.exe" is not inside "...\Game". */
bool gluon_overlay_windows_path_is_inside(const char *program, const char *directory);

/* The same for Unix paths: case-sensitive, and both are resolved first (symlinks, "..") when they exist. */
bool gluon_overlay_unix_path_is_inside(const char *program, const char *directory);

#endif
