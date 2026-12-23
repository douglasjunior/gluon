#ifndef GLUON_ENABLER_STATUS_H
#define GLUON_ENABLER_STATUS_H

#include "locator/anchor_db.h"

#include <stdbool.h>
#include <stddef.h>

/* What the status lines say about the running Steam: the reference used and whether it was made from this binary. */
typedef struct {
    char reference_build[64];                     /* "" when no anchor file is usable */
    char steamclient_uuid[MACHO_UUID_TEXT_BYTES]; /* of the running steamclient.dylib; "" when it cannot be read */
    bool tested;                                  /* that binary is the one the reference was tested on */
} EnablerSteamBuild;

/* running is NULL when the binary's UUID cannot be read. */
void enabler_steam_build_identify(EnablerSteamBuild *build, const AnchorDB *reference, const MachoUuid *running);

/* Pure formatters for JSONL status records. */
int enabler_format_start_line(char *dst, size_t dst_size, const char *process, const EnablerSteamBuild *build,
                              const char *iso_time);
int enabler_format_feature_line(char *dst, size_t dst_size, const char *feature, const char *state,
                                const EnablerSteamBuild *build, const char *detail, const char *iso_time);

/* Side-effectful writers (create parent directories if needed; ignore I/O errors). */
/* A process's start line; the file starts over first once it passes a size limit. */
void enabler_status_write_start(const char *status_file, const char *process, const EnablerSteamBuild *build);
void enabler_status_write_feature(const char *status_file, const char *feature, const char *state,
                                  const EnablerSteamBuild *build, const char *detail);

#endif
