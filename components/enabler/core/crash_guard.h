#ifndef GLUON_CRASH_GUARD_H
#define GLUON_CRASH_GUARD_H

#include "locator/macho_identity.h"

#include <stdbool.h>
#include <stdint.h>

/* Stops a crash loop on an untested Steam build: steam_osx records each attempt to hook one, and hooks it no more once
 * two attempts in a row ended in a crash dump of Steam's own crash handler. It decides in its constructor, before it
 * can start a process that follows the decision, and records the attempt when it hooks, so a steam_osx that exits
 * before that (a restart, a hand-off to the running client) is none. An attempt counts as crashed only on that
 * evidence: a minidump with an exception stream, of the recorded process (pid and start time), written within
 * CRASH_GUARD_WINDOW_SECONDS of its start. A failed assertion of Steam writes a dump without that stream. Anything
 * that cannot be read is no evidence.
 *
 * The window covers a start: Steam's update check, login and library, and opening a game's properties once. A crash
 * later than that does not keep the user out of Steam. */
enum { CRASH_GUARD_WINDOW_SECONDS = 300, CRASH_GUARD_LIMIT = 2 };

/* What was hooked: a change of any of the three starts over. */
typedef struct {
    char steamclient_uuid[MACHO_UUID_TEXT_BYTES];
    char reference_build[64];
    char enabler_uuid[MACHO_UUID_TEXT_BYTES];
} CrashGuardKey;

typedef struct {
    uint32_t pid;
    uint32_t start; /* seconds since the epoch, as a minidump states it */
} CrashGuardProcess;

/* This process. Returns false when the system does not say when it started. */
bool crash_guard_current_process(CrashGuardProcess *out);

/* Whether dumps_dir holds a crash dump of process. The folder is writable by everyone, so its content is untrusted:
 * only regular files of this user are read, links are not followed, and the reads and their number are bounded. */
bool crash_guard_has_crash(const char *dumps_dir, CrashGuardProcess process);

/* Whether self may hook the build of key: judges the attempt on record at record_path and saves the verdict. While
 * the recorded process still runs, the record is left to it. */
bool crash_guard_decide(const char *record_path, const char *dumps_dir, const CrashGuardKey *key,
                        CrashGuardProcess self);

/* Records self's attempt, as it hooks the build it was admitted to. An attempt recorded since the decision, of a
 * process that no longer runs, is judged first; one of a running process keeps the record. */
void crash_guard_record_attempt(const char *record_path, const char *dumps_dir, const CrashGuardKey *key,
                                CrashGuardProcess self);

/* Whether steam_osx's last decision refused the build of key, for the processes that follow it. */
bool crash_guard_refused(const char *record_path, const CrashGuardKey *key);

#endif
