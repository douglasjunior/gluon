#ifndef GLUON_CEG_GUIDS_H
#define GLUON_CEG_GUIDS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* The step of Steam's CEG download job that macOS Steam leaves as a stub. Steam for Linux runs Valve's
 * `legacycompat/steamservice.exe /extractguids <exe>` under the game's compatibility tool, which writes the
 * executable's three DRM GUIDs to `<exe>.guids`; the job then asks Valve for the user's custom binary. These helpers
 * are that step's side-effect-free parts. */

enum { CEG_GUID_BYTES = 16 };

typedef struct {
    uint8_t drm[CEG_GUID_BYTES];
    uint8_t split[CEG_GUID_BYTES];
    uint8_t merge[CEG_GUID_BYTES];
} CegGuids;

/* Parses the contents of `<exe>.guids`: the drm, split and merge GUIDs, 16 bytes each, in that order. Like the Linux
 * client, it accepts them only when the drm and split GUIDs are not all zero (the merge GUID may be). */
bool ceg_guids_parse(const uint8_t *data, size_t size, CegGuids *out);

/* `<exe>.guids`, where steamservice.exe writes the GUIDs. False when it does not fit. */
bool ceg_guids_file_path(const char *exe, char *out, size_t cap);

/* `<library>/steamapps/compatdata/<appid>`, the prefix Steam gives a game installed in
 * `<library>/steamapps/common/<game>/...`. False when the executable is not inside a `steamapps/common` folder or the
 * result does not fit. */
bool ceg_compat_data_path(const char *exe, uint32_t appid, char *out, size_t cap);

#endif
