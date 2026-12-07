#include "core/enabler_log.h"

#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static pthread_mutex_t g_log_lock = PTHREAD_MUTEX_INITIALIZER;
static bool g_verbose = false;
static int g_log_fd = -1;

void gluon_log_init(const char *log_setting) {
    pthread_mutex_lock(&g_log_lock);
    if (log_setting && log_setting[0] != '\0') {
        g_verbose = true;
        if (strcmp(log_setting, "1") != 0 && strcmp(log_setting, "stderr") != 0 && g_log_fd < 0) {
            g_log_fd = open(log_setting, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
        }
    }
    pthread_mutex_unlock(&g_log_lock);
}

bool gluon_log_verbose(void) {
    return g_verbose;
}

static void log_write(bool always, const char *level, const char *fmt, va_list ap) {
    if (!always && !g_verbose) return;

    char buf[1024];
    int prefix_len = snprintf(buf, sizeof(buf), "gluon: enabler:%s ", level);
    if (prefix_len < 0) return;
    size_t pos = (size_t)prefix_len < sizeof(buf) ? (size_t)prefix_len : sizeof(buf) - 1;

    int msg_len = vsnprintf(buf + pos, sizeof(buf) - pos, fmt, ap);
    if (msg_len > 0) {
        size_t avail = sizeof(buf) - pos;
        pos += (size_t)msg_len < avail ? (size_t)msg_len : avail - 1;
    }
    if (pos + 1 < sizeof(buf)) {
        buf[pos++] = '\n';
    } else {
        buf[sizeof(buf) - 1] = '\n';
        pos = sizeof(buf);
    }

    pthread_mutex_lock(&g_log_lock);
    (void)write(STDERR_FILENO, buf, pos);
    if (g_log_fd >= 0) {
        (void)write(g_log_fd, buf, pos);
    }
    pthread_mutex_unlock(&g_log_lock);
}

void gluon_log_info(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    log_write(false, "", fmt, ap);
    va_end(ap);
}

void gluon_log_warn(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    log_write(true, " warning:", fmt, ap);
    va_end(ap);
}

void gluon_log_error(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    log_write(true, " error:", fmt, ap);
    va_end(ap);
}
