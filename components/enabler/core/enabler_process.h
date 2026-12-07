#ifndef GLUON_ENABLER_PROCESS_H
#define GLUON_ENABLER_PROCESS_H

typedef enum {
    ROLE_IGNORE = 0,
    ROLE_STEAM_LAUNCHER,
    ROLE_STEAM_OSX,
    ROLE_STEAM_HELPER
} EnablerProcessRole;

/* Classifies Steam processes from executable path and argv. */
EnablerProcessRole enabler_classify_process(const char *exec_path, int argc, char *const argv[]);

#endif
