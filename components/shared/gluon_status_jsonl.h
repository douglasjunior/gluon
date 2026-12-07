#ifndef GLUON_STATUS_JSONL_H
#define GLUON_STATUS_JSONL_H

#include <fcntl.h>
#include <stddef.h>
#include <stdio.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static inline size_t gluon_json_escape(const char *src, char *dst, size_t dst_size) {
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

static inline void gluon_iso_utc_now(char *buf, size_t buf_size) {
    if (!buf || buf_size == 0) return;
    time_t now = time(NULL);
    struct tm tm_utc;
    if (!gmtime_r(&now, &tm_utc)) {
        snprintf(buf, buf_size, "1970-01-01T00:00:00Z");
        return;
    }
    strftime(buf, buf_size, "%Y-%m-%dT%H:%M:%SZ", &tm_utc);
}

static inline void gluon_mkdir_parents(const char *file_path) {
    if (!file_path) return;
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

static inline void gluon_status_write_line(const char *status_file, const char *line, int len, int open_flags) {
    if (!status_file || status_file[0] == '\0' || !line || len <= 0) return;
    gluon_mkdir_parents(status_file);
    int fd = open(status_file, open_flags, 0644);
    if (fd < 0) return;
    (void)write(fd, line, (size_t)len);
    close(fd);
}

#endif
