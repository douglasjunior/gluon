#ifndef GLUON_OVERLAY_LOADER_H
#define GLUON_OVERLAY_LOADER_H

#include <stdbool.h>

/* What to load and where. Strings are borrowed for the call. NULL and "" mean "none". */
typedef struct {
    /* The libraries Steam passed in STEAM_DYLD_INSERT_LIBRARIES, a colon-separated list. */
    const char *libraries;
    /* Gluon's overlay shim: a path, or none. */
    const char *shim;
    /* The Windows path of the game's install directory (GLUON_GAME_DIRECTORY_VARIABLE). */
    const char *game_directory;
} GluonOverlayConfig;

/* Loads Steam's overlay and Gluon's shim into the calling process when `program`, the Windows program the process runs
 * (argv[1] of a Wine process), is inside `config->game_directory`; Wine's own programs and everything else are left
 * alone. What it loads, in which order and why: docs/STEAM-INTEGRATION-SPEC.md, "Overlay loading". Works once per
 * process. A failure is logged and skipped so a game never stops over its overlay; without a game directory nothing is
 * loaded and one line says so. */
void gluon_overlay_load(const GluonOverlayConfig *config, const char *program);

/* True when `program` is a file under `directory`, both Windows paths: the comparison ignores case (Windows paths are
 * case-insensitive) and matches whole path components, so "...\Game2\a.exe" is not inside "...\Game". */
bool gluon_overlay_path_is_inside(const char *program, const char *directory);

#endif
