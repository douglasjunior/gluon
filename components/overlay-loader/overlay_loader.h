#ifndef GLUON_OVERLAY_LOADER_H
#define GLUON_OVERLAY_LOADER_H

/* Loads Steam's overlay into the calling process the way Gluon's shim expects it: every library of `libraries` (a
 * colon-separated list, as Steam passes in STEAM_DYLD_INSERT_LIBRARIES) with dlopen, then `shim` (a path, or NULL for
 * none), then the shim's install entry point if one is now visible. The overlay is dlopen'd, not inserted by dyld,
 * because the shim applies its __interpose entries itself and routes presents around the system libraries.
 * Returns the number of libraries that loaded. A failure is logged and skipped so a game never stops over its overlay.
 * Runs its work once per process. */
int gluon_overlay_load(const char *libraries, const char *shim);

#endif
