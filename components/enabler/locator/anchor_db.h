#ifndef GLUON_ANCHOR_DB_H
#define GLUON_ANCHOR_DB_H

#include <stdbool.h>
#include <stddef.h>

#define ANCHOR_STR_MAX 128
#define WEBPATCH_ANCHOR_MAX 8

typedef struct {
    int schema_version;
    bool validated;
    char steam_build[64];

    char compat_enable_str[ANCHOR_STR_MAX];
    int compat_flag_offset_hint;

    char oslist_override_str[ANCHOR_STR_MAX];

    char webui_dispatch_str[ANCHOR_STR_MAX];
    char webui_recvpkt_str[ANCHOR_STR_MAX];
    char webui_broadcast_str[ANCHOR_STR_MAX];
    char webui_specify_str[ANCHOR_STR_MAX];
    char webui_async_send_str[ANCHOR_STR_MAX];
    char webui_serialize_body_str[ANCHOR_STR_MAX];
    char webui_tools_vec_str[ANCHOR_STR_MAX];
    char webui_mappings_map_str[ANCHOR_STR_MAX];

    char terminate_step_str[ANCHOR_STR_MAX];

    char webpatch_anchors[WEBPATCH_ANCHOR_MAX][ANCHOR_STR_MAX];
    size_t webpatch_anchor_count;
} AnchorDB;

void anchor_db_init_defaults(AnchorDB *db, const char *steam_build);
bool anchor_db_parse_json(const char *json_text, AnchorDB *out);
void anchor_db_load(const char *anchors_dir, const char *steam_build, AnchorDB *out, bool *out_used_fallback);

#endif
