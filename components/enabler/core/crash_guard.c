#include "core/crash_guard.h"

#include "core/enabler_io.h"

#include <dirent.h>
#include <fcntl.h>
#include <limits.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

/* The minidump format (Microsoft's MINIDUMP_HEADER, MINIDUMP_DIRECTORY and MINIDUMP_MISC_INFO), little-endian. */
enum {
    HEADER_BYTES = 32,
    HEADER_STREAM_COUNT_AT = 8,
    HEADER_DIRECTORY_AT = 12,
    HEADER_TIME_AT = 20,
    ENTRY_BYTES = 12,
    STREAM_EXCEPTION = 6,
    STREAM_MISC_INFO = 15,
    EXCEPTION_MIN_BYTES = 8, /* the thread and the exception code */
    MISC_BYTES = 16,         /* up to the process start time */
    MISC_FLAGS_AT = 4,
    MISC_PID_AT = 8,
    MISC_START_AT = 12,
    MISC_HAS_PID_AND_TIMES = 3,
};
static const uint32_t k_dump_magic = 0x504d444dU; /* "MDMP" */

/* Bounds on what the dumps folder can make a start of Steam read. */
enum {
    MAX_ENTRIES_SEEN = 4096,
    MAX_DUMPS_READ = 32,
    MAX_DUMP_BYTES = 64 * 1024 * 1024,
    MAX_STREAMS = 128,
    MAX_RECORD_BYTES = 512,
};

static const char k_record_format[] = "gluon-crash-guard 1\n%36s %63s %36s %u %u %u\n";

static uint32_t read_u32(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static bool read_at(int fd, uint64_t offset, uint64_t file_size, void *out, size_t len) {
    if (offset > file_size || len > file_size - offset) return false;
    return pread(fd, out, len, (off_t)offset) == (ssize_t)len;
}

static bool dump_is_crash_of(int fd, uint64_t size, CrashGuardProcess process) {
    uint8_t header[HEADER_BYTES];
    if (!read_at(fd, 0, size, header, sizeof(header)) || read_u32(header) != k_dump_magic) return false;
    uint32_t written = read_u32(header + HEADER_TIME_AT);
    if (written < process.start || written - process.start > CRASH_GUARD_WINDOW_SECONDS) return false;
    uint32_t count = read_u32(header + HEADER_STREAM_COUNT_AT);
    uint32_t directory = read_u32(header + HEADER_DIRECTORY_AT);
    if (count > MAX_STREAMS) return false;

    bool exception = false, same_process = false;
    for (uint32_t i = 0; i < count; i++) {
        uint8_t entry[ENTRY_BYTES];
        if (!read_at(fd, (uint64_t)directory + (uint64_t)i * ENTRY_BYTES, size, entry, sizeof(entry))) return false;
        uint32_t type = read_u32(entry);
        uint64_t length = read_u32(entry + 4), at = read_u32(entry + 8);
        if (type != STREAM_EXCEPTION && type != STREAM_MISC_INFO) continue;
        if (at > size || length > size - at) return false;
        if (type == STREAM_EXCEPTION) {
            exception = length >= EXCEPTION_MIN_BYTES;
            continue;
        }
        uint8_t misc[MISC_BYTES];
        if (length < sizeof(misc) || !read_at(fd, at, size, misc, sizeof(misc))) return false;
        same_process = (read_u32(misc + MISC_FLAGS_AT) & MISC_HAS_PID_AND_TIMES) == MISC_HAS_PID_AND_TIMES &&
                       read_u32(misc + MISC_PID_AT) == process.pid && read_u32(misc + MISC_START_AT) == process.start;
    }
    return exception && same_process;
}

/* A dump is this user's regular file, written since the process started. */
static bool may_be_its_dump(const struct stat *st, CrashGuardProcess process) {
    return S_ISREG(st->st_mode) && st->st_uid == geteuid() && st->st_size >= HEADER_BYTES &&
           st->st_size <= MAX_DUMP_BYTES && st->st_mtime >= (time_t)process.start;
}

static bool is_dump_name(const char *name) {
    static const char k_suffix[] = ".dmp";
    size_t len = strlen(name), suffix = sizeof(k_suffix) - 1;
    return len > suffix && strcmp(name + len - suffix, k_suffix) == 0;
}

bool crash_guard_has_crash(const char *dumps_dir, CrashGuardProcess process) {
    int dir_fd = open(dumps_dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (dir_fd < 0) return false;
    DIR *dir = fdopendir(dir_fd);
    if (!dir) {
        close(dir_fd);
        return false;
    }
    bool crashed = false;
    unsigned seen = 0, read = 0;
    struct dirent *e;
    while (!crashed && seen++ < MAX_ENTRIES_SEEN && read < MAX_DUMPS_READ && (e = readdir(dir)) != NULL) {
        struct stat st;
        if (!is_dump_name(e->d_name) || fstatat(dir_fd, e->d_name, &st, AT_SYMLINK_NOFOLLOW) != 0 ||
            !may_be_its_dump(&st, process)) {
            continue;
        }
        /* O_NONBLOCK: a FIFO put in the file's place after the check must not hang Steam's start. */
        int fd = openat(dir_fd, e->d_name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) continue;
        read++;
        crashed =
            fstat(fd, &st) == 0 && may_be_its_dump(&st, process) && dump_is_crash_of(fd, (uint64_t)st.st_size, process);
        close(fd);
    }
    closedir(dir);
    return crashed;
}

static bool process_start(pid_t pid, uint32_t *out) {
    int mib[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid};
    struct kinfo_proc info;
    size_t size = sizeof(info);
    if (sysctl(mib, sizeof(mib) / sizeof(mib[0]), &info, &size, NULL, 0) != 0 || size < sizeof(info)) return false;
    *out = (uint32_t)info.kp_proc.p_starttime.tv_sec;
    return true;
}

bool crash_guard_current_process(CrashGuardProcess *out) {
    out->pid = (uint32_t)getpid();
    return process_start(getpid(), &out->start);
}

static bool is_running(CrashGuardProcess process) {
    uint32_t start = 0;
    return process.pid <= INT_MAX && process_start((pid_t)process.pid, &start) && start == process.start;
}

/* What was hooked, how many attempts in a row crashed, and the attempt not judged yet (pid 0: none). */
typedef struct {
    CrashGuardKey key;
    unsigned crashes;
    CrashGuardProcess attempt;
} Record;

static bool load_record(const char *path, Record *out) {
    size_t len = 0;
    char *text = enabler_read_file_bounded(path, MAX_RECORD_BYTES, &len);
    if (!text) return false;
    CrashGuardKey *k = &out->key;
    bool read = sscanf(text, k_record_format, k->steamclient_uuid, k->reference_build, k->enabler_uuid, &out->crashes,
                       &out->attempt.pid, &out->attempt.start) == 6;
    free(text);
    return read;
}

/* Written beside the record and renamed over it, so a start never reads half of one. */
static void save_record(const char *path, const Record *r) {
    char text[MAX_RECORD_BYTES], temporary[PATH_MAX];
    int len = snprintf(text, sizeof(text), "gluon-crash-guard 1\n%s %s %s %u %u %u\n", r->key.steamclient_uuid,
                       r->key.reference_build, r->key.enabler_uuid, r->crashes, r->attempt.pid, r->attempt.start);
    int path_len = snprintf(temporary, sizeof(temporary), "%s.%d", path, (int)getpid());
    if (len <= 0 || (size_t)len >= sizeof(text) || path_len <= 0 || (size_t)path_len >= sizeof(temporary)) return;
    int fd = open(temporary, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return;
    bool written = write(fd, text, (size_t)len) == len;
    close(fd);
    if (!written || rename(temporary, path) != 0) unlink(temporary);
}

static bool same_key(const CrashGuardKey *a, const CrashGuardKey *b) {
    return strcmp(a->steamclient_uuid, b->steamclient_uuid) == 0 &&
           strcmp(a->reference_build, b->reference_build) == 0 && strcmp(a->enabler_uuid, b->enabler_uuid) == 0;
}

/* The record of key; a fresh one when the record is missing, unreadable or of another build or enabler. */
static Record load_record_of(const char *path, const CrashGuardKey *key) {
    Record record;
    if (!load_record(path, &record) || !same_key(&record.key, key)) record = (Record){.key = *key};
    return record;
}

/* Counts how the attempt on record ended. Returns false while it has not: another process than self runs it. */
static bool judge_attempt(Record *record, const char *dumps_dir, CrashGuardProcess self) {
    if (record->attempt.pid == 0) return true;
    if (record->attempt.pid != self.pid && is_running(record->attempt)) return false;
    record->crashes = crash_guard_has_crash(dumps_dir, record->attempt) ? record->crashes + 1 : 0;
    record->attempt = (CrashGuardProcess){0};
    return true;
}

bool crash_guard_refused(const char *record_path, const CrashGuardKey *key) {
    Record record = load_record_of(record_path, key);
    /* A pending attempt was admitted. */
    return record.attempt.pid == 0 && record.crashes >= CRASH_GUARD_LIMIT;
}

bool crash_guard_decide(const char *record_path, const char *dumps_dir, const CrashGuardKey *key,
                        CrashGuardProcess self) {
    Record record = load_record_of(record_path, key);
    /* A second process of a running Steam. */
    if (!judge_attempt(&record, dumps_dir, self)) return true;
    save_record(record_path, &record);
    return record.crashes < CRASH_GUARD_LIMIT;
}

void crash_guard_record_attempt(const char *record_path, const char *dumps_dir, const CrashGuardKey *key,
                                CrashGuardProcess self) {
    Record record = load_record_of(record_path, key);
    if (!judge_attempt(&record, dumps_dir, self)) return;
    record.attempt = self;
    save_record(record_path, &record);
}
