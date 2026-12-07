#include "locator/anchor_db.h"

#include <ctype.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void set_str(char *dst, size_t dst_size, const char *src) {
    if (!dst || dst_size == 0) return;
    snprintf(dst, dst_size, "%s", src ? src : "");
}

void anchor_db_init_defaults(AnchorDB *db, const char *steam_build) {
    memset(db, 0, sizeof(*db));
    db->schema_version = 1;
    db->validated = false;
    set_str(db->steam_build, sizeof(db->steam_build), steam_build ? steam_build : "unknown");

    set_str(db->compat_enable_str, sizeof(db->compat_enable_str), "CCompatManager::BIsCompatibilityToolEnabled");
    db->compat_flag_offset_hint = 0x810;

    set_str(db->oslist_override_str, sizeof(db->oslist_override_str), "pTool != nullptr");

    set_str(db->webui_dispatch_str, sizeof(db->webui_dispatch_str), "no handler for message: %s");
    set_str(db->webui_recvpkt_str, sizeof(db->webui_recvpkt_str), "CWebUITransport::RecvPkt");
    set_str(db->webui_broadcast_str, sizeof(db->webui_broadcast_str), "ThreadedBroadcastNotification");
    set_str(db->webui_specify_str, sizeof(db->webui_specify_str), "CCompatManager::InternalSpecifyCompatTool");
    set_str(db->webui_async_send_str, sizeof(db->webui_async_send_str), "CProtoBufMsg::BAsyncSend");
    set_str(db->webui_serialize_body_str, sizeof(db->webui_serialize_body_str),
            "pEnd == m_ReplacementBody.Base() + m_ReplacementBody.Count()");
    set_str(db->webui_tools_vec_str, sizeof(db->webui_tools_vec_str), "m_vecCompatTools");
    set_str(db->webui_mappings_map_str, sizeof(db->webui_mappings_map_str), "m_mapAppMappings");

    set_str(db->terminate_step_str, sizeof(db->terminate_step_str),
            "m_eCurStep >= k_EStepKillSoft && m_eCurStep <= k_EStepDone");

    set_str(db->webpatch_anchors[0], ANCHOR_STR_MAX, "#AppProperties_CompatibilityPage");
    set_str(db->webpatch_anchors[1], ANCHOR_STR_MAX, "#Settings_Page_Compatibility");
    set_str(db->webpatch_anchors[2], ANCHOR_STR_MAX, "#Settings_SteamPlay_SteamPlay");
    db->webpatch_anchor_count = 3;
}

typedef struct {
    const char *p;
} JsonCursor;

static void skip_ws(JsonCursor *c) {
    while (*c->p && isspace((unsigned char)*c->p)) c->p++;
}

static bool parse_json_string(JsonCursor *c, char *out, size_t out_size) {
    skip_ws(c);
    if (*c->p != '"') return false;
    c->p++;
    size_t i = 0;
    while (*c->p && *c->p != '"') {
        unsigned char ch = (unsigned char)*c->p++;
        if (ch == '\\') {
            char esc = *c->p++;
            if (!esc) return false;
            switch (esc) {
                case '"':
                case '\\':
                case '/':
                    ch = (unsigned char)esc;
                    break;
                case 'n':
                    ch = '\n';
                    break;
                case 'r':
                    ch = '\r';
                    break;
                case 't':
                    ch = '\t';
                    break;
                default:
                    ch = (unsigned char)esc;
                    break;
            }
        }
        if (out && i + 1 < out_size) {
            out[i++] = (char)ch;
        }
    }
    if (*c->p != '"') return false;
    c->p++;
    if (out && out_size > 0) out[i] = '\0';
    return true;
}

static bool parse_json_int(JsonCursor *c, int *out_val) {
    skip_ws(c);
    char *end = NULL;
    long v = strtol(c->p, &end, 10);
    if (end == c->p) return false;
    c->p = end;
    if (out_val) *out_val = (int)v;
    return true;
}

static bool skip_json_value(JsonCursor *c);

static bool skip_json_container(JsonCursor *c, char open_ch, char close_ch) {
    if (*c->p != open_ch) return false;
    c->p++;
    skip_ws(c);
    if (*c->p == close_ch) {
        c->p++;
        return true;
    }
    while (*c->p) {
        if (open_ch == '{') {
            if (!parse_json_string(c, NULL, 0)) return false;
            skip_ws(c);
            if (*c->p != ':') return false;
            c->p++;
        }
        if (!skip_json_value(c)) return false;
        skip_ws(c);
        if (*c->p == ',') {
            c->p++;
            continue;
        }
        if (*c->p == close_ch) {
            c->p++;
            return true;
        }
        return false;
    }
    return false;
}

static bool skip_json_value(JsonCursor *c) {
    skip_ws(c);
    char ch = *c->p;
    if (ch == '"') return parse_json_string(c, NULL, 0);
    if (ch == '{') return skip_json_container(c, '{', '}');
    if (ch == '[') return skip_json_container(c, '[', ']');
    if (ch == '-' || isdigit((unsigned char)ch)) {
        int dummy;
        return parse_json_int(c, &dummy);
    }
    if (strncmp(c->p, "true", 4) == 0) {
        c->p += 4;
        return true;
    }
    if (strncmp(c->p, "false", 5) == 0) {
        c->p += 5;
        return true;
    }
    if (strncmp(c->p, "null", 4) == 0) {
        c->p += 4;
        return true;
    }
    return false;
}

static bool parse_object(JsonCursor *c, bool (*on_field)(const char *key, JsonCursor *val, void *ctx), void *ctx) {
    skip_ws(c);
    if (*c->p != '{') return false;
    c->p++;
    skip_ws(c);
    if (*c->p == '}') {
        c->p++;
        return true;
    }
    while (*c->p) {
        char key[64];
        if (!parse_json_string(c, key, sizeof(key))) return false;
        skip_ws(c);
        if (*c->p != ':') return false;
        c->p++;
        skip_ws(c);
        if (!on_field(key, c, ctx)) return false;
        skip_ws(c);
        if (*c->p == ',') {
            c->p++;
            continue;
        }
        if (*c->p == '}') {
            c->p++;
            return true;
        }
        return false;
    }
    return false;
}

static bool on_compat_enable(const char *key, JsonCursor *c, void *ctx) {
    AnchorDB *db = (AnchorDB *)ctx;
    if (strcmp(key, "string") == 0) return parse_json_string(c, db->compat_enable_str, sizeof(db->compat_enable_str));
    if (strcmp(key, "flag_offset_hint") == 0) return parse_json_int(c, &db->compat_flag_offset_hint);
    return skip_json_value(c);
}

static bool on_oslist(const char *key, JsonCursor *c, void *ctx) {
    AnchorDB *db = (AnchorDB *)ctx;
    if (strcmp(key, "string") == 0) return parse_json_string(c, db->oslist_override_str, sizeof(db->oslist_override_str));
    return skip_json_value(c);
}

static bool on_webui(const char *key, JsonCursor *c, void *ctx) {
    AnchorDB *db = (AnchorDB *)ctx;
    if (strcmp(key, "dispatch_string") == 0) return parse_json_string(c, db->webui_dispatch_str, sizeof(db->webui_dispatch_str));
    if (strcmp(key, "recvpkt_string") == 0) return parse_json_string(c, db->webui_recvpkt_str, sizeof(db->webui_recvpkt_str));
    if (strcmp(key, "broadcast_string") == 0) return parse_json_string(c, db->webui_broadcast_str, sizeof(db->webui_broadcast_str));
    if (strcmp(key, "specify_string") == 0) return parse_json_string(c, db->webui_specify_str, sizeof(db->webui_specify_str));
    if (strcmp(key, "async_send_string") == 0) return parse_json_string(c, db->webui_async_send_str, sizeof(db->webui_async_send_str));
    if (strcmp(key, "serialize_body_string") == 0) return parse_json_string(c, db->webui_serialize_body_str, sizeof(db->webui_serialize_body_str));
    if (strcmp(key, "tools_vec_string") == 0) return parse_json_string(c, db->webui_tools_vec_str, sizeof(db->webui_tools_vec_str));
    if (strcmp(key, "mappings_map_string") == 0) return parse_json_string(c, db->webui_mappings_map_str, sizeof(db->webui_mappings_map_str));
    return skip_json_value(c);
}

static bool on_terminate(const char *key, JsonCursor *c, void *ctx) {
    AnchorDB *db = (AnchorDB *)ctx;
    if (strcmp(key, "string") == 0) return parse_json_string(c, db->terminate_step_str, sizeof(db->terminate_step_str));
    return skip_json_value(c);
}

static bool on_anchors(const char *key, JsonCursor *c, void *ctx) {
    if (strcmp(key, "compat_enable") == 0) return parse_object(c, on_compat_enable, ctx);
    if (strcmp(key, "oslist_override") == 0) return parse_object(c, on_oslist, ctx);
    if (strcmp(key, "compat_webui") == 0) return parse_object(c, on_webui, ctx);
    if (strcmp(key, "terminate_fallback") == 0) return parse_object(c, on_terminate, ctx);
    return skip_json_value(c);
}

static bool on_webpatch(const char *key, JsonCursor *c, void *ctx) {
    AnchorDB *db = (AnchorDB *)ctx;
    if (strcmp(key, "anchors") == 0) {
        skip_ws(c);
        if (*c->p != '[') return false;
        c->p++;
        db->webpatch_anchor_count = 0;
        skip_ws(c);
        if (*c->p == ']') {
            c->p++;
            return true;
        }
        while (*c->p) {
            char tmp[ANCHOR_STR_MAX];
            if (!parse_json_string(c, tmp, sizeof(tmp))) return false;
            if (db->webpatch_anchor_count < WEBPATCH_ANCHOR_MAX) {
                set_str(db->webpatch_anchors[db->webpatch_anchor_count++], ANCHOR_STR_MAX, tmp);
            }
            skip_ws(c);
            if (*c->p == ',') {
                c->p++;
                continue;
            }
            if (*c->p == ']') {
                c->p++;
                return true;
            }
            return false;
        }
        return false;
    }
    return skip_json_value(c);
}

static bool on_root(const char *key, JsonCursor *c, void *ctx) {
    AnchorDB *db = (AnchorDB *)ctx;
    if (strcmp(key, "schema_version") == 0) return parse_json_int(c, &db->schema_version);
    if (strcmp(key, "steam_build") == 0) return parse_json_string(c, db->steam_build, sizeof(db->steam_build));
    if (strcmp(key, "anchors") == 0) return parse_object(c, on_anchors, ctx);
    if (strcmp(key, "webpatch") == 0) return parse_object(c, on_webpatch, ctx);
    return skip_json_value(c);
}

bool anchor_db_parse_json(const char *json_text, AnchorDB *out) {
    if (!json_text || !out) return false;
    anchor_db_init_defaults(out, "unknown");
    JsonCursor c = { .p = json_text };
    if (!parse_object(&c, on_root, out)) return false;
    return out->schema_version == 1;
}

static char *read_bounded_file(const char *path, size_t max_bytes) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NULL;

    size_t cap = 4096;
    size_t len = 0;
    char *buf = (char *)malloc(cap);
    if (!buf) {
        close(fd);
        return NULL;
    }

    for (;;) {
        if (len + 1 >= cap) {
            if (cap - 1 >= max_bytes) {
                free(buf);
                close(fd);
                return NULL;
            }
            size_t next_cap = cap * 2;
            if (next_cap > max_bytes + 1) next_cap = max_bytes + 1;
            char *grown = (char *)realloc(buf, next_cap);
            if (!grown) {
                free(buf);
                close(fd);
                return NULL;
            }
            buf = grown;
            cap = next_cap;
        }
        ssize_t n = read(fd, buf + len, cap - 1 - len);
        if (n < 0) {
            free(buf);
            close(fd);
            return NULL;
        }
        if (n == 0) break;
        len += (size_t)n;
    }
    close(fd);

    if (len == 0) {
        free(buf);
        return NULL;
    }
    buf[len] = '\0';
    return buf;
}

void anchor_db_load(const char *anchors_dir, const char *steam_build, AnchorDB *out, bool *out_used_fallback) {
    if (out_used_fallback) *out_used_fallback = true;
    anchor_db_init_defaults(out, steam_build);
    if (!anchors_dir || !steam_build || strcmp(steam_build, "unknown") == 0) return;

    char path[768];
    snprintf(path, sizeof(path), "%s/%s.json", anchors_dir, steam_build);
    char *buf = read_bounded_file(path, 1024 * 1024);
    if (!buf) return;

    AnchorDB parsed;
    bool ok = anchor_db_parse_json(buf, &parsed);
    free(buf);
    if (ok && strcmp(parsed.steam_build, steam_build) == 0) {
        parsed.validated = true;
        *out = parsed;
        if (out_used_fallback) *out_used_fallback = false;
    }
}
