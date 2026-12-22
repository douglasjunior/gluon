#include "core/enabler_status.h"

#include "gluon_status_jsonl.h"

#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>

void enabler_steam_build_identify(EnablerSteamBuild *build, const AnchorDB *reference, const MachoUuid *running) {
    memset(build, 0, sizeof(*build));
    if (running) macho_uuid_format(running, build->steamclient_uuid);
    if (!reference->loaded) return;
    snprintf(build->reference_build, sizeof(build->reference_build), "%s", reference->steam_build);
    build->tested = running && macho_uuid_equal(running, &reference->steamclient_uuid);
}

/* The "tested" value of a line: null for a binary whose UUID could not be read. */
static const char *tested_json(const EnablerSteamBuild *build) {
    if (build->steamclient_uuid[0] == '\0') return "null";
    return build->tested ? "true" : "false";
}

int enabler_format_start_line(char *dst, size_t dst_size, const char *process, const EnablerSteamBuild *build,
                              const char *iso_time) {
    char proc_esc[128], reference_esc[128], uuid_esc[64], time_esc[64];
    gluon_json_escape(process, proc_esc, sizeof(proc_esc));
    gluon_json_escape(build->reference_build, reference_esc, sizeof(reference_esc));
    gluon_json_escape(build->steamclient_uuid, uuid_esc, sizeof(uuid_esc));
    gluon_json_escape(iso_time, time_esc, sizeof(time_esc));
    int n = snprintf(dst, dst_size,
                     "{\"source\":\"enabler\",\"event\":\"start\",\"process\":\"%s\",\"reference_build\":\"%s\","
                     "\"tested\":%s,\"steamclient_uuid\":\"%s\",\"time\":\"%s\"}\n",
                     proc_esc, reference_esc, tested_json(build), uuid_esc, time_esc);
    if (n < 0 || (size_t)n >= dst_size) return -1;
    return n;
}

int enabler_format_feature_line(char *dst, size_t dst_size, const char *feature, const char *state,
                                const EnablerSteamBuild *build, const char *detail, const char *iso_time) {
    char feat_esc[128], state_esc[64], reference_esc[128], detail_esc[512], time_esc[64];
    gluon_json_escape(feature, feat_esc, sizeof(feat_esc));
    gluon_json_escape(state, state_esc, sizeof(state_esc));
    gluon_json_escape(build->reference_build, reference_esc, sizeof(reference_esc));
    gluon_json_escape(detail, detail_esc, sizeof(detail_esc));
    gluon_json_escape(iso_time, time_esc, sizeof(time_esc));
    int n = snprintf(dst, dst_size,
                     "{\"source\":\"enabler\",\"event\":\"feature\",\"feature\":\"%s\",\"state\":\"%s\","
                     "\"reference_build\":\"%s\",\"tested\":%s,\"detail\":\"%s\",\"time\":\"%s\"}\n",
                     feat_esc, state_esc, reference_esc, tested_json(build), detail_esc, time_esc);
    if (n < 0 || (size_t)n >= dst_size) return -1;
    return n;
}

/* Lines are appended across Steam starts so reports from a game still running survive a Steam restart; the file
 * starts over once it passes this size. */
enum { STATUS_FILE_MAX_BYTES = 64 * 1024 };

void enabler_status_write_start(const char *status_file, const char *process, const EnablerSteamBuild *build) {
    char iso[32];
    char line[512];
    gluon_iso_utc_now(iso, sizeof(iso));
    int n = enabler_format_start_line(line, sizeof(line), process, build, iso);
    struct stat st;
    bool full = stat(status_file, &st) == 0 && st.st_size >= STATUS_FILE_MAX_BYTES;
    gluon_status_write_line(status_file, line, n, O_WRONLY | O_CREAT | O_CLOEXEC | (full ? O_TRUNC : O_APPEND));
}

void enabler_status_write_feature(const char *status_file, const char *feature, const char *state,
                                  const EnablerSteamBuild *build, const char *detail) {
    char iso[32];
    char line[1024];
    gluon_iso_utc_now(iso, sizeof(iso));
    int n = enabler_format_feature_line(line, sizeof(line), feature, state, build, detail, iso);
    gluon_status_write_line(status_file, line, n, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC);
}
