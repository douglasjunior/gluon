#ifndef GLUON_ENABLER_CONFIG_H
#define GLUON_ENABLER_CONFIG_H

#include <stdbool.h>
#include <stddef.h>

typedef enum {
    ROLE_IGNORE = 0,
    ROLE_STEAM_LAUNCHER,
    ROLE_STEAM_OSX,
    ROLE_STEAM_HELPER
} EnablerProcessRole;

typedef struct {
    char app_support[512];
    char status_file[512];
    char anchors_dir[512];
    char steam_build[64];
    char disable_list[256];
    char log_setting[512];
} EnablerConfig;

void enabler_config_load(EnablerConfig *cfg, const char *exec_path);
bool enabler_config_is_disabled(const EnablerConfig *cfg, const char *feature_name);

/* Pure helper for classifying Steam processes from executable path and argv. */
EnablerProcessRole enabler_classify_process(const char *exec_path, int argc, char *const argv[]);

/* Pure helper for parsing Steam build version from steam_client_osx.manifest text. */
bool enabler_parse_manifest_build(const char *text, char *out_build, size_t out_size);

#endif
