#include "core/enabler_io.h"

#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>

enum { ENABLER_IO_INITIAL_CAP = 4096 };

char *enabler_read_fd_bounded(int fd, size_t max_bytes, size_t *out_len) {
    if (out_len) *out_len = 0;
    if (fd < 0 || max_bytes == 0) return NULL;

    size_t cap = ENABLER_IO_INITIAL_CAP;
    if (cap > max_bytes + 1) cap = max_bytes + 1;
    size_t len = 0;
    char *buf = (char *)malloc(cap);
    if (!buf) return NULL;

    for (;;) {
        if (len + 1 >= cap) {
            if (cap - 1 >= max_bytes) {
                free(buf);
                return NULL;
            }
            size_t next_cap = cap * 2;
            if (next_cap > max_bytes + 1) next_cap = max_bytes + 1;
            char *grown = (char *)realloc(buf, next_cap);
            if (!grown) {
                free(buf);
                return NULL;
            }
            buf = grown;
            cap = next_cap;
        }
        ssize_t n = read(fd, buf + len, cap - 1 - len);
        if (n < 0) {
            free(buf);
            return NULL;
        }
        if (n == 0) break;
        len += (size_t)n;
    }

    if (len == 0) {
        free(buf);
        return NULL;
    }
    buf[len] = '\0';
    if (out_len) *out_len = len;
    return buf;
}

char *enabler_read_file_bounded(const char *path, size_t max_bytes, size_t *out_len) {
    if (out_len) *out_len = 0;
    if (!path || max_bytes == 0) return NULL;

    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NULL;

    char *buf = enabler_read_fd_bounded(fd, max_bytes, out_len);
    close(fd);
    return buf;
}
