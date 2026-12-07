#include "core/enabler_status.h"

#include "gluon_status_jsonl.h"

#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>

int enabler_format_start_line(char *dst, size_t dst_size, const char *process, const char *steam_build,
                              const char *iso_time) {
    char proc_esc[128], build_esc[128], time_esc[64];
    gluon_json_escape(process ? process : "unknown", proc_esc, sizeof(proc_esc));
    gluon_json_escape(steam_build ? steam_build : "unknown", build_esc, sizeof(build_esc));
    gluon_json_escape(iso_time ? iso_time : "", time_esc, sizeof(time_esc));
    int n = snprintf(dst, dst_size,
                     "{\"source\":\"enabler\",\"event\":\"start\",\"process\":\"%s\",\"steam_build\":\"%s\","
                     "\"time\":\"%s\"}\n",
                     proc_esc, build_esc, time_esc);
    if (n < 0 || (size_t)n >= dst_size) return -1;
    return n;
}

int enabler_format_feature_line(char *dst, size_t dst_size, const char *feature, const char *state,
                                const char *steam_build, const char *detail, const char *iso_time) {
    char feat_esc[128], state_esc[64], build_esc[128], detail_esc[512], time_esc[64];
    gluon_json_escape(feature ? feature : "unknown", feat_esc, sizeof(feat_esc));
    gluon_json_escape(state ? state : "failed", state_esc, sizeof(state_esc));
    gluon_json_escape(steam_build ? steam_build : "unknown", build_esc, sizeof(build_esc));
    gluon_json_escape(detail ? detail : "", detail_esc, sizeof(detail_esc));
    gluon_json_escape(iso_time ? iso_time : "", time_esc, sizeof(time_esc));
    int n = snprintf(dst, dst_size,
                     "{\"source\":\"enabler\",\"event\":\"feature\",\"feature\":\"%s\",\"state\":\"%s\","
                     "\"steam_build\":\"%s\",\"detail\":\"%s\",\"time\":\"%s\"}\n",
                     feat_esc, state_esc, build_esc, detail_esc, time_esc);
    if (n < 0 || (size_t)n >= dst_size) return -1;
    return n;
}

/* Lines are appended across Steam starts so reports from a game still running survive a Steam restart; the file
 * starts over once it passes this size. */
enum { STATUS_FILE_MAX_BYTES = 64 * 1024 };

void enabler_status_reset_and_write_start(const char *status_file, const char *process, const char *steam_build) {
    char iso[32];
    char line[512];
    gluon_iso_utc_now(iso, sizeof(iso));
    int n = enabler_format_start_line(line, sizeof(line), process, steam_build, iso);
    struct stat st;
    int flags = O_WRONLY | O_CREAT | O_CLOEXEC;
    if (status_file && stat(status_file, &st) == 0 && st.st_size >= STATUS_FILE_MAX_BYTES) {
        flags |= O_TRUNC;
    } else {
        flags |= O_APPEND;
    }
    gluon_status_write_line(status_file, line, n, flags);
}

void enabler_status_write_start(const char *status_file, const char *process, const char *steam_build) {
    char iso[32];
    char line[512];
    gluon_iso_utc_now(iso, sizeof(iso));
    int n = enabler_format_start_line(line, sizeof(line), process, steam_build, iso);
    gluon_status_write_line(status_file, line, n, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC);
}

void enabler_status_write_feature(const char *status_file, const char *feature, const char *state,
                                  const char *steam_build, const char *detail) {
    char iso[32];
    char line[1024];
    gluon_iso_utc_now(iso, sizeof(iso));
    int n = enabler_format_feature_line(line, sizeof(line), feature, state, steam_build, detail, iso);
    gluon_status_write_line(status_file, line, n, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC);
}
