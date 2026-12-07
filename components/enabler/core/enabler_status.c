#include "core/enabler_status.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

size_t enabler_json_escape(const char *src, char *dst, size_t dst_size) {
    if (!dst || dst_size == 0) return 0;
    if (!src) {
        dst[0] = '\0';
        return 0;
    }
    size_t out = 0;
    for (const unsigned char *p = (const unsigned char *)src; *p && out + 1 < dst_size; p++) {
        unsigned char c = *p;
        if (c == '"' || c == '\\') {
            if (out + 2 >= dst_size) break;
            dst[out++] = '\\';
            dst[out++] = (char)c;
        } else if (c == '\n') {
            if (out + 2 >= dst_size) break;
            dst[out++] = '\\';
            dst[out++] = 'n';
        } else if (c == '\r') {
            if (out + 2 >= dst_size) break;
            dst[out++] = '\\';
            dst[out++] = 'r';
        } else if (c == '\t') {
            if (out + 2 >= dst_size) break;
            dst[out++] = '\\';
            dst[out++] = 't';
        } else if (c < 0x20) {
            if (out + 6 >= dst_size) break;
            snprintf(dst + out, dst_size - out, "\\u%04x", c);
            out += 6;
        } else {
            dst[out++] = (char)c;
        }
    }
    dst[out] = '\0';
    return out;
}

static void current_iso_utc(char *buf, size_t buf_size) {
    time_t now = time(NULL);
    struct tm tm_utc;
    if (!gmtime_r(&now, &tm_utc)) {
        snprintf(buf, buf_size, "1970-01-01T00:00:00Z");
        return;
    }
    strftime(buf, buf_size, "%Y-%m-%dT%H:%M:%SZ", &tm_utc);
}

int enabler_format_start_line(char *dst, size_t dst_size, const char *process, const char *steam_build,
                              const char *iso_time) {
    char proc_esc[128], build_esc[128], time_esc[64];
    enabler_json_escape(process ? process : "unknown", proc_esc, sizeof(proc_esc));
    enabler_json_escape(steam_build ? steam_build : "unknown", build_esc, sizeof(build_esc));
    enabler_json_escape(iso_time ? iso_time : "", time_esc, sizeof(time_esc));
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
    enabler_json_escape(feature ? feature : "unknown", feat_esc, sizeof(feat_esc));
    enabler_json_escape(state ? state : "failed", state_esc, sizeof(state_esc));
    enabler_json_escape(steam_build ? steam_build : "unknown", build_esc, sizeof(build_esc));
    enabler_json_escape(detail ? detail : "", detail_esc, sizeof(detail_esc));
    enabler_json_escape(iso_time ? iso_time : "", time_esc, sizeof(time_esc));
    int n = snprintf(dst, dst_size,
                     "{\"source\":\"enabler\",\"event\":\"feature\",\"feature\":\"%s\",\"state\":\"%s\","
                     "\"steam_build\":\"%s\",\"detail\":\"%s\",\"time\":\"%s\"}\n",
                     feat_esc, state_esc, build_esc, detail_esc, time_esc);
    if (n < 0 || (size_t)n >= dst_size) return -1;
    return n;
}

static void mkdir_parents(const char *file_path) {
    char tmp[512];
    snprintf(tmp, sizeof(tmp), "%s", file_path);
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            (void)mkdir(tmp, 0755);
            *p = '/';
        }
    }
}

static void write_line_flags(const char *status_file, const char *line, int len, int open_flags) {
    if (!status_file || status_file[0] == '\0' || !line || len <= 0) return;
    mkdir_parents(status_file);
    int fd = open(status_file, open_flags, 0644);
    if (fd < 0) return;
    (void)write(fd, line, (size_t)len);
    close(fd);
}

void enabler_status_reset_and_write_start(const char *status_file, const char *process, const char *steam_build) {
    char iso[32];
    char line[512];
    current_iso_utc(iso, sizeof(iso));
    int n = enabler_format_start_line(line, sizeof(line), process, steam_build, iso);
    struct stat st;
    int flags = O_WRONLY | O_CREAT | O_CLOEXEC;
    if (status_file && stat(status_file, &st) == 0 && st.st_size >= 64 * 1024) {
        flags |= O_TRUNC;
    } else {
        flags |= O_APPEND;
    }
    write_line_flags(status_file, line, n, flags);
}

void enabler_status_write_start(const char *status_file, const char *process, const char *steam_build) {
    char iso[32];
    char line[512];
    current_iso_utc(iso, sizeof(iso));
    int n = enabler_format_start_line(line, sizeof(line), process, steam_build, iso);
    write_line_flags(status_file, line, n, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC);
}

void enabler_status_write_feature(const char *status_file, const char *feature, const char *state,
                                  const char *steam_build, const char *detail) {
    char iso[32];
    char line[1024];
    current_iso_utc(iso, sizeof(iso));
    int n = enabler_format_feature_line(line, sizeof(line), feature, state, steam_build, detail, iso);
    write_line_flags(status_file, line, n, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC);
}
