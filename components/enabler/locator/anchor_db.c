#include "locator/anchor_db.h"

#include "core/enabler_io.h"

#include <ctype.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const char *p;
} JsonCursor;

typedef struct {
    const char *key;
    uint32_t *dst;
} U32Field;

typedef struct {
    const char *key;
    char *dst;
    size_t dst_size;
} StrField;

static void set_str(char *dst, size_t dst_size, const char *src) {
    if (!dst || dst_size == 0) return;
    snprintf(dst, dst_size, "%s", src ? src : "");
}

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
                case 'n': ch = '\n'; break;
                case 'r': ch = '\r'; break;
                case 't': ch = '\t'; break;
                default: ch = (unsigned char)esc; break;
            }
        }
        if (out && i + 1 < out_size) out[i++] = (char)ch;
    }
    if (*c->p != '"') return false;
    c->p++;
    if (out && out_size > 0) out[i] = '\0';
    return true;
}

static bool parse_json_long(JsonCursor *c, long *out_val) {
    skip_ws(c);
    char *end = NULL;
    long v = strtol(c->p, &end, 10);
    if (end == c->p) return false;
    c->p = end;
    if (out_val) *out_val = v;
    return true;
}

static bool parse_json_u32(JsonCursor *c, uint32_t *out_val) {
    long v = 0;
    if (!parse_json_long(c, &v) || v < 0 || v > (long)UINT32_MAX) return false;
    if (out_val) *out_val = (uint32_t)v;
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
        long dummy = 0;
        return parse_json_long(c, &dummy);
    }
    if (strncmp(c->p, "true", 4) == 0) { c->p += 4; return true; }
    if (strncmp(c->p, "false", 5) == 0) { c->p += 5; return true; }
    if (strncmp(c->p, "null", 4) == 0) { c->p += 4; return true; }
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

static bool match_u32_table(const char *key, JsonCursor *c, const U32Field *fields, size_t n, bool *handled) {
    for (size_t i = 0; i < n; i++) {
        if (strcmp(key, fields[i].key) == 0) {
            *handled = true;
            return parse_json_u32(c, fields[i].dst);
        }
    }
    *handled = false;
    return true;
}

static bool match_str_table(const char *key, JsonCursor *c, const StrField *fields, size_t n, bool *handled) {
    for (size_t i = 0; i < n; i++) {
        if (strcmp(key, fields[i].key) == 0) {
            *handled = true;
            return parse_json_string(c, fields[i].dst, fields[i].dst_size);
        }
    }
    *handled = false;
    return true;
}

static bool on_compat_enable(const char *key, JsonCursor *c, void *ctx) {
    CompatEnableAnchor *a = &((AnchorDB *)ctx)->compat_enable;
    if (strcmp(key, "string") == 0) return parse_json_string(c, a->string, sizeof(a->string));
    const U32Field fields[] = {
        {"flag_offset", &a->flag_offset},
        {"prologue_scan_back", &a->prologue_scan_back},
        {"flag_scan_window", &a->flag_scan_window},
        {"ctor_scan_back", &a->ctor_scan_back},
    };
    bool handled = false;
    bool ok = match_u32_table(key, c, fields, sizeof(fields) / sizeof(fields[0]), &handled);
    return handled ? ok : skip_json_value(c);
}

static bool on_oslist(const char *key, JsonCursor *c, void *ctx) {
    OslistOverrideAnchor *a = &((AnchorDB *)ctx)->oslist_override;
    if (strcmp(key, "string") == 0) return parse_json_string(c, a->string, sizeof(a->string));
    const U32Field fields[] = {
        {"prologue_scan_back", &a->prologue_scan_back},
        {"caller_scan_window", &a->caller_scan_window},
    };
    bool handled = false;
    bool ok = match_u32_table(key, c, fields, sizeof(fields) / sizeof(fields[0]), &handled);
    return handled ? ok : skip_json_value(c);
}

static bool on_webui(const char *key, JsonCursor *c, void *ctx) {
    CompatWebuiAnchor *w = &((AnchorDB *)ctx)->compat_webui;
    const StrField strs[] = {
        {"dispatch_string", w->dispatch_string, sizeof(w->dispatch_string)},
        {"recvpkt_string", w->recvpkt_string, sizeof(w->recvpkt_string)},
        {"broadcast_string", w->broadcast_string, sizeof(w->broadcast_string)},
        {"specify_string", w->specify_string, sizeof(w->specify_string)},
        {"async_send_string", w->async_send_string, sizeof(w->async_send_string)},
        {"serialize_body_string", w->serialize_body_string, sizeof(w->serialize_body_string)},
        {"tools_vec_string", w->tools_vec_string, sizeof(w->tools_vec_string)},
        {"mappings_map_string", w->mappings_map_string, sizeof(w->mappings_map_string)},
    };
    bool handled = false;
    bool ok = match_str_table(key, c, strs, sizeof(strs) / sizeof(strs[0]), &handled);
    if (handled) return ok;

    if (strcmp(key, "specify_priority") == 0) {
        long v = 0;
        if (!parse_json_long(c, &v) || v < INT32_MIN || v > INT32_MAX) return false;
        w->specify_priority = (int32_t)v;
        return true;
    }

    const U32Field u32s[] = {
        {"dispatch_scan_back", &w->dispatch_scan_back}, {"recvpkt_scan_back", &w->recvpkt_scan_back},
        {"broadcast_scan_back", &w->broadcast_scan_back}, {"specify_scan_back", &w->specify_scan_back},
        {"async_send_scan_back", &w->async_send_scan_back}, {"serialize_body_scan_back", &w->serialize_body_scan_back},
        {"dispatch_helper_window", &w->dispatch_helper_window}, {"dispatch_stack_offset", &w->dispatch_stack_offset},
        {"reply_msg_type", &w->reply_msg_type}, {"reply_alloc_size", &w->reply_alloc_size},
        {"req_msg_stack_size", &w->req_msg_stack_size}, {"req_invalid_offset", &w->req_invalid_offset},
        {"msg_header_offset", &w->msg_header_offset}, {"msg_type_offset", &w->msg_type_offset},
        {"msg_body_vec_offset", &w->msg_body_vec_offset}, {"hdr_target_name_offset", &w->hdr_target_name_offset},
        {"hdr_eresult_offset", &w->hdr_eresult_offset}, {"hdr_flags_offset", &w->hdr_flags_offset},
        {"hdr_flags_mask", &w->hdr_flags_mask}, {"tools_vec_offset", &w->tools_vec_offset},
        {"tools_vec_elems_offset", &w->tools_vec_elems_offset}, {"tools_vec_count_offset", &w->tools_vec_count_offset},
        {"tool_entry_stride", &w->tool_entry_stride}, {"tool_name_offset", &w->tool_name_offset},
        {"tool_display_name_offset", &w->tool_display_name_offset}, {"mappings_map_offset", &w->mappings_map_offset},
        {"map_nodes_offset", &w->map_nodes_offset}, {"map_count_offset", &w->map_count_offset},
        {"map_node_stride", &w->map_node_stride}, {"map_node_key_offset", &w->map_node_key_offset},
        {"map_node_val_offset", &w->map_node_val_offset}, {"mapping_name_offset", &w->mapping_name_offset},
        {"vtable_type_name_slot", &w->vtable_type_name_slot}, {"vtable_byte_size_slot", &w->vtable_byte_size_slot},
        {"vtable_serialize_slot", &w->vtable_serialize_slot}, {"vtable_dtor_slot", &w->vtable_dtor_slot},
        {"cpp_string_sso_flag_offset", &w->cpp_string_sso_flag_offset},
    };
    ok = match_u32_table(key, c, u32s, sizeof(u32s) / sizeof(u32s[0]), &handled);
    return handled ? ok : skip_json_value(c);
}

static bool on_terminate(const char *key, JsonCursor *c, void *ctx) {
    TerminateAnchor *t = &((AnchorDB *)ctx)->terminate_fallback;
    if (strcmp(key, "string") == 0) return parse_json_string(c, t->string, sizeof(t->string));
    const U32Field fields[] = {
        {"prologue_scan_back", &t->prologue_scan_back},
        {"step_scan_window", &t->step_scan_window},
        {"action_scan_window", &t->action_scan_window},
        {"kill_timeout_ms", &t->kill_timeout_ms},
        {"branch_lookahead", &t->branch_lookahead},
    };
    bool handled = false;
    bool ok = match_u32_table(key, c, fields, sizeof(fields) / sizeof(fields[0]), &handled);
    return handled ? ok : skip_json_value(c);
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
    if (strcmp(key, "gate_scan_back") == 0) return parse_json_u32(c, &db->webpatch_gate_scan_back);
    if (strcmp(key, "anchors") != 0) return skip_json_value(c);

    skip_ws(c);
    if (*c->p != '[') return false;
    c->p++;
    db->webpatch_anchor_count = 0;
    skip_ws(c);
    if (*c->p == ']') { c->p++; return true; }
    while (*c->p) {
        char tmp[ANCHOR_STR_MAX];
        if (!parse_json_string(c, tmp, sizeof(tmp))) return false;
        if (db->webpatch_anchor_count < WEBPATCH_ANCHOR_MAX) {
            set_str(db->webpatch_anchors[db->webpatch_anchor_count++], ANCHOR_STR_MAX, tmp);
        }
        skip_ws(c);
        if (*c->p == ',') { c->p++; continue; }
        if (*c->p == ']') { c->p++; return true; }
        return false;
    }
    return false;
}

static bool on_root(const char *key, JsonCursor *c, void *ctx) {
    AnchorDB *db = (AnchorDB *)ctx;
    if (strcmp(key, "schema_version") == 0) {
        long v = 0;
        if (!parse_json_long(c, &v)) return false;
        db->schema_version = (int)v;
        return true;
    }
    if (strcmp(key, "steam_build") == 0) return parse_json_string(c, db->steam_build, sizeof(db->steam_build));
    if (strcmp(key, "anchors") == 0) return parse_object(c, on_anchors, ctx);
    if (strcmp(key, "webpatch") == 0) return parse_object(c, on_webpatch, ctx);
    return skip_json_value(c);
}

static bool anchor_db_is_complete(const AnchorDB *db) {
    const CompatEnableAnchor *ce = &db->compat_enable;
    const OslistOverrideAnchor *oo = &db->oslist_override;
    const CompatWebuiAnchor *cw = &db->compat_webui;
    const TerminateAnchor *tf = &db->terminate_fallback;

    if (db->schema_version != ANCHOR_SCHEMA_VERSION || db->steam_build[0] == '\0') return false;
    if (ce->string[0] == '\0' || ce->flag_offset == 0 || ce->prologue_scan_back == 0 ||
        ce->flag_scan_window == 0 || ce->ctor_scan_back == 0) return false;
    if (oo->string[0] == '\0' || oo->prologue_scan_back == 0 || oo->caller_scan_window == 0) return false;
    if (cw->dispatch_string[0] == '\0' || cw->recvpkt_string[0] == '\0' || cw->broadcast_string[0] == '\0' ||
        cw->specify_string[0] == '\0' || cw->async_send_string[0] == '\0' || cw->serialize_body_string[0] == '\0' ||
        cw->tools_vec_string[0] == '\0' || cw->mappings_map_string[0] == '\0') return false;
    if (cw->dispatch_helper_window == 0 || cw->reply_msg_type == 0 || cw->reply_alloc_size == 0 ||
        cw->req_msg_stack_size == 0 || cw->tools_vec_offset == 0 || cw->mappings_map_offset == 0 ||
        cw->tool_entry_stride == 0 || cw->map_node_stride == 0) return false;
    if (tf->string[0] == '\0' || tf->prologue_scan_back == 0 || tf->step_scan_window == 0 ||
        tf->action_scan_window == 0 || tf->kill_timeout_ms == 0 || tf->branch_lookahead == 0) return false;
    if (db->webpatch_anchor_count == 0 || db->webpatch_gate_scan_back == 0) return false;
    return true;
}

bool anchor_db_parse_json(const char *json_text, AnchorDB *out) {
    if (!json_text || !out) return false;
    memset(out, 0, sizeof(*out));
    JsonCursor c = { .p = json_text };
    if (!parse_object(&c, on_root, out)) return false;
    return anchor_db_is_complete(out);
}

bool anchor_db_load(const char *anchors_dir, const char *steam_build, AnchorDB *out) {
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    set_str(out->steam_build, sizeof(out->steam_build), steam_build ? steam_build : "unknown");
    if (!anchors_dir || !steam_build || strcmp(steam_build, "unknown") == 0) return false;

    char path[768];
    snprintf(path, sizeof(path), "%s/%s.json", anchors_dir, steam_build);
    char *buf = enabler_read_file_bounded(path, 1024 * 1024, NULL);
    if (!buf) return false;

    AnchorDB parsed;
    bool ok = anchor_db_parse_json(buf, &parsed);
    free(buf);
    if (ok && strcmp(parsed.steam_build, steam_build) == 0) {
        parsed.validated = true;
        *out = parsed;
        return true;
    }
    return false;
}
