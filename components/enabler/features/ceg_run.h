#ifndef GLUON_CEG_RUN_H
#define GLUON_CEG_RUN_H

#include "core/enabler_config.h"

#include <limits.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Runs Valve's legacycompat/SteamService.exe for Steam's CEG steps the way Steam for Linux does, under the game's
 * compatibility tool: `<Gluon runtime>/gluon run <app support>/legacycompat/SteamService.exe <args>`, in the game's
 * prefix, from the app-support folder (steamservice.exe names its servicecall files relative to it). */

typedef struct {
    uint32_t appid;
    char exe[PATH_MAX];
} CegGame;

/* Finds Gluon's launcher and Valve's file; false (with why in detail) when Gluon's compatibility tool is missing. */
bool ceg_run_init(const EnablerConfig *cfg, char *detail, size_t detail_cap);

/* How long a run may take before it is stopped (tests shorten it). */
void ceg_run_set_timeout_ms(int timeout_ms);

/* The folder of Valve's legacycompat files in Gluon's app-support folder. */
const char *ceg_legacycompat_dir(void);

/* The game whose CEG download job runs. The GUID step records it; the service calls that follow during the same job
 * do not name a game, so they run in the prefix of the last game whose job started. Steam runs one launch's DRM step
 * at a time; two CEG jobs at once could run a call in the other game's prefix. */
void ceg_game_set(uint32_t appid, const char *exe);
bool ceg_game_get(CegGame *out);

/* Runs SteamService.exe with args for game and waits for it; past the timeout it stops the run and every process it
 * started. True when it exited with status 0. */
bool ceg_run_steamservice(const CegGame *game, const char *const *args, size_t arg_count);

#endif
