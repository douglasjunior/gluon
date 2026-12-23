#ifndef GLUON_ENABLER_CONFIG_H
#define GLUON_ENABLER_CONFIG_H

#include "core/enabler_status.h"

#include <stdbool.h>
#include <limits.h>
#include <stddef.h>

typedef struct {
    char app_support[512];
    char status_file[512];
    char anchors_dir[512];
    char steam_support[512];
    char compat_tools_dir[512];
    char crash_guard_file[PATH_MAX]; /* the crash guard's record */
    char crash_dumps_dir[64];        /* where Steam's crash handler writes its minidumps */
    char steamclient_path[PATH_MAX]; /* the steamclient.dylib this process loads */
    EnablerSteamBuild build;         /* filled by enabler_init once the reference is loaded */
    char disable_list[256];
    char log_setting[512];
} EnablerConfig;

void enabler_config_load(EnablerConfig *cfg, const char *exec_path);
/* The folder of Gluon's runtime: the real path of its compatibility tool in Steam's compatibilitytools.d. Writes ""
 * and returns false when the tool is not there or out_cap is smaller than PATH_MAX. */
bool enabler_config_gluon_runtime_dir(const EnablerConfig *cfg, char *out_dir, size_t out_cap);
bool enabler_config_is_disabled(const EnablerConfig *cfg, const char *feature_name);

#endif
