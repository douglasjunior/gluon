#include "gluon_status_jsonl.h"

#include <fcntl.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_REPORTED_IFACES 128
#define MAX_IFACE_NAME_LEN  128

static pthread_mutex_t g_iface_lock = PTHREAD_MUTEX_INITIALIZER;
static char g_reported[MAX_REPORTED_IFACES][MAX_IFACE_NAME_LEN];
static size_t g_reported_count = 0;

static bool record_once(const char *version) {
    bool is_new = true;
    pthread_mutex_lock(&g_iface_lock);
    for (size_t i = 0; i < g_reported_count; i++) {
        if (strcmp(g_reported[i], version) == 0) {
            is_new = false;
            break;
        }
    }
    if (is_new && g_reported_count < MAX_REPORTED_IFACES) {
        snprintf(g_reported[g_reported_count], MAX_IFACE_NAME_LEN, "%s", version);
        g_reported_count++;
    }
    pthread_mutex_unlock(&g_iface_lock);
    return is_new;
}

void gluon_report_missing_interface(const char *version) {
    if (!version || !*version) return;
    if (!record_once(version)) return;

    const char *appid = getenv("SteamAppId");
    if (!appid || !*appid) appid = "unknown";

    fprintf(stderr, "gluon: steam: missing interface %s (appid %s)\n", version, appid);
    fflush(stderr);

    const char *status_path = getenv("GLUON_STEAM_STATUS_FILE");
    if (!status_path || !*status_path) return;

    char ts[32];
    gluon_iso_utc_now(ts, sizeof(ts));

    char esc_iface[512], esc_appid[128], line[1024];
    gluon_json_escape(version, esc_iface, sizeof(esc_iface));
    gluon_json_escape(appid, esc_appid, sizeof(esc_appid));

    int len = snprintf(line, sizeof(line),
                       "{\"source\":\"lsteamclient\",\"event\":\"missing_interface\","
                       "\"interface\":\"%s\",\"appid\":\"%s\",\"time\":\"%s\"}\n",
                       esc_iface, esc_appid, ts);
    gluon_status_write_line(status_path, line, len, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC);
}
