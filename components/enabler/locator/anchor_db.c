#include "locator/anchor_db.h"

#include "core/enabler_io.h"
#include "core/enabler_text.h"

#include <ctype.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { ANCHOR_MAX_FILE_BYTES = 1024 * 1024 };

typedef enum {
    FIELD_U32_NONZERO = 0,
    FIELD_U32_ALLOW_ZERO,
    FIELD_I32,
    FIELD_NONEMPTY_STR,
} FieldKind;

typedef struct {
    const char *key;
    FieldKind kind;
    void *dst;
    size_t dst_size;
    bool seen;
} FieldSpec;

typedef struct {
    const char *prefix;
    FieldSpec *specs;
    size_t count;
    char *err_buf;
    size_t err_cap;
} ObjectSchema;

typedef struct {
    AnchorDB *db;
    bool seen_anchors;
    bool seen_webpatch;
    bool seen_compat_enable;
    bool seen_oslist;
    bool seen_compat_webui;
    bool seen_unverified_layout;
    bool seen_terminate;
    bool seen_webpatch_anchors;
    bool seen_webpatch_gate;
    char *err_buf;
    size_t err_cap;
} ParseState;

static void set_err(char *err_buf, size_t err_cap, const char *msg) {
    if (err_buf && err_cap > 0 && err_buf[0] == '\0') {
        snprintf(err_buf, err_cap, "%s", msg);
    }
}

static void set_key_err(char *err_buf, size_t err_cap, const char *fmt, const char *prefix, const char *key) {
    if (!err_buf || err_cap == 0 || err_buf[0] != '\0') return;
    char full_key[192];
    if (prefix && prefix[0] != '\0' && key && key[0] != '\0') {
        snprintf(full_key, sizeof(full_key), "%s.%s", prefix, key);
    } else if (prefix && prefix[0] != '\0') {
        snprintf(full_key, sizeof(full_key), "%s", prefix);
    } else {
        snprintf(full_key, sizeof(full_key), "%s", key ? key : "");
    }
    snprintf(err_buf, err_cap, fmt, full_key);
}

static bool parse_json_long(TextCursor *c, long *out_val) {
    text_skip_ws(c);
    char *end = NULL;
    long v = strtol(c->p, &end, 10);
    if (end == c->p) return false;
    c->p = end;
    if (out_val) *out_val = v;
    return true;
}

static bool skip_json_value(TextCursor *c);

static bool skip_json_container(TextCursor *c, char open_ch, char close_ch) {
    if (*c->p != open_ch) return false;
    c->p++;
    text_skip_ws(c);
    if (*c->p == close_ch) {
        c->p++;
        return true;
    }
    while (*c->p) {
        if (open_ch == '{') {
            if (!text_parse_quoted_string(c, NULL, 0)) return false;
            text_skip_ws(c);
            if (*c->p != ':') return false;
            c->p++;
        }
        if (!skip_json_value(c)) return false;
        text_skip_ws(c);
        if (*c->p == ',') { c->p++; continue; }
        if (*c->p == close_ch) { c->p++; return true; }
        return false;
    }
    return false;
}

static bool skip_json_value(TextCursor *c) {
    text_skip_ws(c);
    char ch = *c->p;
    if (ch == '"') return text_parse_quoted_string(c, NULL, 0);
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

static bool parse_object(TextCursor *c, bool (*on_field)(const char *key, TextCursor *val, void *ctx), void *ctx) {
    text_skip_ws(c);
    if (*c->p != '{') return false;
    c->p++;
    text_skip_ws(c);
    if (*c->p == '}') { c->p++; return true; }
    while (*c->p) {
        char key[64];
        if (!text_parse_quoted_string(c, key, sizeof(key))) return false;
        text_skip_ws(c);
        if (*c->p != ':') return false;
        c->p++;
        text_skip_ws(c);
        if (!on_field(key, c, ctx)) return false;
        text_skip_ws(c);
        if (*c->p == ',') { c->p++; continue; }
        if (*c->p == '}') { c->p++; return true; }
        return false;
    }
    return false;
}

static bool parse_field_value(FieldSpec *f, TextCursor *c) {
    if (f->kind == FIELD_NONEMPTY_STR) {
        char *dst = (char *)f->dst;
        return text_parse_quoted_string(c, dst, f->dst_size) && dst[0] != '\0';
    }
    long v = 0;
    if (!parse_json_long(c, &v)) return false;
    if (f->kind == FIELD_I32) {
        if (v < INT32_MIN || v > INT32_MAX) return false;
        *(int32_t *)f->dst = (int32_t)v;
        return true;
    }
    if (v < 0 || v > (long)UINT32_MAX) return false;
    if (f->kind == FIELD_U32_NONZERO && v == 0) return false;
    *(uint32_t *)f->dst = (uint32_t)v;
    return true;
}

static bool on_schema_field(const char *key, TextCursor *c, void *ctx) {
    ObjectSchema *s = (ObjectSchema *)ctx;
    for (size_t i = 0; i < s->count; i++) {
        if (strcmp(key, s->specs[i].key) != 0) continue;
        s->specs[i].seen = true;
        if (!parse_field_value(&s->specs[i], c)) {
            set_key_err(s->err_buf, s->err_cap, "invalid value for '%s'", s->prefix, key);
            return false;
        }
        return true;
    }
    return skip_json_value(c);
}

static bool parse_and_verify_schema(TextCursor *c, const char *prefix, FieldSpec *specs, size_t count,
                                    char *err_buf, size_t err_cap) {
    ObjectSchema schema = { .prefix = prefix, .specs = specs, .count = count, .err_buf = err_buf, .err_cap = err_cap };
    if (!parse_object(c, on_schema_field, &schema)) {
        set_key_err(err_buf, err_cap, "malformed object '%s'", prefix, "");
        return false;
    }
    for (size_t i = 0; i < count; i++) {
        if (!specs[i].seen) {
            set_key_err(err_buf, err_cap, "missing key '%s'", prefix, specs[i].key);
            return false;
        }
    }
    return true;
}

static bool parse_unverified_layout(TextCursor *c, CompatWebuiUnverifiedLayout *u, char *err_buf, size_t err_cap) {
    FieldSpec specs[] = {
        {"req_msg_stack_size", FIELD_U32_NONZERO, &u->req_msg_stack_size, 0, false},
        {"req_invalid_offset", FIELD_U32_NONZERO, &u->req_invalid_offset, 0, false},
        {"msg_header_offset", FIELD_U32_NONZERO, &u->msg_header_offset, 0, false},
        {"msg_type_offset", FIELD_U32_NONZERO, &u->msg_type_offset, 0, false},
        {"hdr_target_name_offset", FIELD_U32_NONZERO, &u->hdr_target_name_offset, 0, false},
        {"hdr_eresult_offset", FIELD_U32_NONZERO, &u->hdr_eresult_offset, 0, false},
        {"hdr_flags_offset", FIELD_U32_NONZERO, &u->hdr_flags_offset, 0, false},
        {"hdr_flags_mask", FIELD_U32_NONZERO, &u->hdr_flags_mask, 0, false},
        {"tools_vec_elems_offset", FIELD_U32_ALLOW_ZERO, &u->tools_vec_elems_offset, 0, false},
        {"tools_vec_count_offset", FIELD_U32_NONZERO, &u->tools_vec_count_offset, 0, false},
        {"tool_entry_stride", FIELD_U32_NONZERO, &u->tool_entry_stride, 0, false},
        {"tool_name_offset", FIELD_U32_NONZERO, &u->tool_name_offset, 0, false},
        {"tool_display_name_offset", FIELD_U32_NONZERO, &u->tool_display_name_offset, 0, false},
        {"map_nodes_offset", FIELD_U32_NONZERO, &u->map_nodes_offset, 0, false},
        {"map_count_offset", FIELD_U32_NONZERO, &u->map_count_offset, 0, false},
        {"map_node_stride", FIELD_U32_NONZERO, &u->map_node_stride, 0, false},
        {"map_node_key_offset", FIELD_U32_ALLOW_ZERO, &u->map_node_key_offset, 0, false},
        {"map_node_val_offset", FIELD_U32_NONZERO, &u->map_node_val_offset, 0, false},
        {"mapping_name_offset", FIELD_U32_ALLOW_ZERO, &u->mapping_name_offset, 0, false},
        {"specify_priority", FIELD_I32, &u->specify_priority, 0, false},
        {"vtable_type_name_slot", FIELD_U32_NONZERO, &u->vtable_type_name_slot, 0, false},
        {"vtable_byte_size_slot", FIELD_U32_NONZERO, &u->vtable_byte_size_slot, 0, false},
        {"vtable_serialize_slot", FIELD_U32_NONZERO, &u->vtable_serialize_slot, 0, false},
        {"vtable_dtor_slot", FIELD_U32_NONZERO, &u->vtable_dtor_slot, 0, false},
        {"cpp_string_sso_flag_offset", FIELD_U32_NONZERO, &u->cpp_string_sso_flag_offset, 0, false},
    };
    return parse_and_verify_schema(c, "anchors.compat_webui.unverified_layout", specs,
                                   sizeof(specs) / sizeof(specs[0]), err_buf, err_cap);
}

typedef struct {
    ParseState *ps;
    FieldSpec *specs;
    size_t count;
} WebuiParseCtx;

static bool on_webui_field(const char *key, TextCursor *c, void *ctx) {
    WebuiParseCtx *wc = (WebuiParseCtx *)ctx;
    if (strcmp(key, "unverified_layout") == 0) {
        wc->ps->seen_unverified_layout = true;
        return parse_unverified_layout(c, &wc->ps->db->compat_webui.unverified_layout,
                                       wc->ps->err_buf, wc->ps->err_cap);
    }
    ObjectSchema schema = {
        .prefix = "anchors.compat_webui", .specs = wc->specs, .count = wc->count,
        .err_buf = wc->ps->err_buf, .err_cap = wc->ps->err_cap
    };
    return on_schema_field(key, c, &schema);
}

static bool parse_webui(TextCursor *c, ParseState *ps) {
    CompatWebuiAnchor *w = &ps->db->compat_webui;
    FieldSpec specs[] = {
        {"dispatch_string", FIELD_NONEMPTY_STR, w->dispatch_string, sizeof(w->dispatch_string), false},
        {"recvpkt_string", FIELD_NONEMPTY_STR, w->recvpkt_string, sizeof(w->recvpkt_string), false},
        {"broadcast_string", FIELD_NONEMPTY_STR, w->broadcast_string, sizeof(w->broadcast_string), false},
        {"specify_string", FIELD_NONEMPTY_STR, w->specify_string, sizeof(w->specify_string), false},
        {"async_send_string", FIELD_NONEMPTY_STR, w->async_send_string, sizeof(w->async_send_string), false},
        {"serialize_body_string", FIELD_NONEMPTY_STR, w->serialize_body_string, sizeof(w->serialize_body_string), false},
        {"tools_vec_string", FIELD_NONEMPTY_STR, w->tools_vec_string, sizeof(w->tools_vec_string), false},
        {"mappings_map_string", FIELD_NONEMPTY_STR, w->mappings_map_string, sizeof(w->mappings_map_string), false},
        {"dispatch_scan_back", FIELD_U32_NONZERO, &w->dispatch_scan_back, 0, false},
        {"recvpkt_scan_back", FIELD_U32_NONZERO, &w->recvpkt_scan_back, 0, false},
        {"broadcast_scan_back", FIELD_U32_NONZERO, &w->broadcast_scan_back, 0, false},
        {"specify_scan_back", FIELD_U32_NONZERO, &w->specify_scan_back, 0, false},
        {"async_send_scan_back", FIELD_U32_NONZERO, &w->async_send_scan_back, 0, false},
        {"serialize_body_scan_back", FIELD_U32_NONZERO, &w->serialize_body_scan_back, 0, false},
        {"dispatch_helper_window", FIELD_U32_NONZERO, &w->dispatch_helper_window, 0, false},
        {"dispatch_stack_offset", FIELD_U32_NONZERO, &w->dispatch_stack_offset, 0, false},
        {"reply_msg_type", FIELD_U32_NONZERO, &w->reply_msg_type, 0, false},
        {"reply_alloc_size", FIELD_U32_NONZERO, &w->reply_alloc_size, 0, false},
        {"msg_body_vec_offset", FIELD_U32_NONZERO, &w->msg_body_vec_offset, 0, false},
        {"tools_vec_offset", FIELD_U32_NONZERO, &w->tools_vec_offset, 0, false},
        {"mappings_map_offset", FIELD_U32_NONZERO, &w->mappings_map_offset, 0, false},
    };
    size_t count = sizeof(specs) / sizeof(specs[0]);
    WebuiParseCtx wctx = { .ps = ps, .specs = specs, .count = count };
    if (!parse_object(c, on_webui_field, &wctx)) return false;
    for (size_t i = 0; i < count; i++) {
        if (!specs[i].seen) {
            set_key_err(ps->err_buf, ps->err_cap, "missing key '%s'", "anchors.compat_webui", specs[i].key);
            return false;
        }
    }
    if (!ps->seen_unverified_layout) {
        set_err(ps->err_buf, ps->err_cap, "missing key 'anchors.compat_webui.unverified_layout'");
        return false;
    }
    return true;
}

static bool parse_compat_enable(TextCursor *c, ParseState *ps) {
    CompatEnableAnchor *ce = &ps->db->compat_enable;
    FieldSpec specs[] = {
        {"string", FIELD_NONEMPTY_STR, ce->string, sizeof(ce->string), false},
        {"flag_offset", FIELD_U32_NONZERO, &ce->flag_offset, 0, false},
        {"prologue_scan_back", FIELD_U32_NONZERO, &ce->prologue_scan_back, 0, false},
        {"flag_scan_window", FIELD_U32_NONZERO, &ce->flag_scan_window, 0, false},
        {"ctor_scan_back", FIELD_U32_NONZERO, &ce->ctor_scan_back, 0, false},
    };
    return parse_and_verify_schema(c, "anchors.compat_enable", specs, sizeof(specs) / sizeof(specs[0]),
                                   ps->err_buf, ps->err_cap);
}

static bool parse_oslist(TextCursor *c, ParseState *ps) {
    OslistOverrideAnchor *oo = &ps->db->oslist_override;
    FieldSpec specs[] = {
        {"string", FIELD_NONEMPTY_STR, oo->string, sizeof(oo->string), false},
        {"prologue_scan_back", FIELD_U32_NONZERO, &oo->prologue_scan_back, 0, false},
        {"caller_scan_window", FIELD_U32_NONZERO, &oo->caller_scan_window, 0, false},
    };
    return parse_and_verify_schema(c, "anchors.oslist_override", specs, sizeof(specs) / sizeof(specs[0]),
                                   ps->err_buf, ps->err_cap);
}

static bool parse_terminate(TextCursor *c, ParseState *ps) {
    TerminateAnchor *tf = &ps->db->terminate_fallback;
    FieldSpec specs[] = {
        {"string", FIELD_NONEMPTY_STR, tf->string, sizeof(tf->string), false},
        {"prologue_scan_back", FIELD_U32_NONZERO, &tf->prologue_scan_back, 0, false},
        {"step_scan_window", FIELD_U32_NONZERO, &tf->step_scan_window, 0, false},
        {"action_scan_window", FIELD_U32_NONZERO, &tf->action_scan_window, 0, false},
        {"kill_timeout_ms", FIELD_U32_NONZERO, &tf->kill_timeout_ms, 0, false},
        {"branch_lookahead", FIELD_U32_NONZERO, &tf->branch_lookahead, 0, false},
    };
    return parse_and_verify_schema(c, "anchors.terminate_fallback", specs, sizeof(specs) / sizeof(specs[0]),
                                   ps->err_buf, ps->err_cap);
}

static bool on_anchors_field(const char *key, TextCursor *c, void *ctx) {
    ParseState *ps = (ParseState *)ctx;
    if (strcmp(key, "compat_enable") == 0) { ps->seen_compat_enable = true; return parse_compat_enable(c, ps); }
    if (strcmp(key, "oslist_override") == 0) { ps->seen_oslist = true; return parse_oslist(c, ps); }
    if (strcmp(key, "compat_webui") == 0) { ps->seen_compat_webui = true; return parse_webui(c, ps); }
    if (strcmp(key, "terminate_fallback") == 0) { ps->seen_terminate = true; return parse_terminate(c, ps); }
    return skip_json_value(c);
}

static bool parse_webpatch_anchors_array(TextCursor *c, AnchorDB *db) {
    text_skip_ws(c);
    if (*c->p != '[') return false;
    c->p++;
    db->webpatch_anchor_count = 0;
    text_skip_ws(c);
    if (*c->p == ']') { c->p++; return false; }
    while (*c->p) {
        char tmp[ANCHOR_STR_MAX];
        if (!text_parse_quoted_string(c, tmp, sizeof(tmp)) || tmp[0] == '\0') return false;
        if (db->webpatch_anchor_count < WEBPATCH_ANCHOR_MAX) {
            snprintf(db->webpatch_anchors[db->webpatch_anchor_count++], ANCHOR_STR_MAX, "%s", tmp);
        }
        text_skip_ws(c);
        if (*c->p == ',') { c->p++; continue; }
        if (*c->p == ']') { c->p++; return db->webpatch_anchor_count > 0; }
        return false;
    }
    return false;
}

static bool on_webpatch_field(const char *key, TextCursor *c, void *ctx) {
    ParseState *ps = (ParseState *)ctx;
    if (strcmp(key, "gate_scan_back") == 0) {
        ps->seen_webpatch_gate = true;
        long v = 0;
        if (!parse_json_long(c, &v) || v <= 0 || v > (long)UINT32_MAX) {
            set_err(ps->err_buf, ps->err_cap, "invalid value for 'webpatch.gate_scan_back'");
            return false;
        }
        ps->db->webpatch_gate_scan_back = (uint32_t)v;
        return true;
    }
    if (strcmp(key, "anchors") == 0) {
        ps->seen_webpatch_anchors = true;
        if (!parse_webpatch_anchors_array(c, ps->db)) {
            set_err(ps->err_buf, ps->err_cap, "invalid value for 'webpatch.anchors'");
            return false;
        }
        return true;
    }
    return skip_json_value(c);
}

static bool on_root_field(const char *key, TextCursor *c, void *ctx) {
    ParseState *ps = (ParseState *)ctx;
    if (strcmp(key, "schema_version") == 0) {
        long v = 0;
        if (!parse_json_long(c, &v) || v != ANCHOR_SCHEMA_VERSION) {
            set_err(ps->err_buf, ps->err_cap, "invalid value for 'schema_version'");
            return false;
        }
        ps->db->schema_version = (int)v;
        return true;
    }
    if (strcmp(key, "steam_build") == 0) {
        if (!text_parse_quoted_string(c, ps->db->steam_build, sizeof(ps->db->steam_build)) ||
            ps->db->steam_build[0] == '\0') {
            set_err(ps->err_buf, ps->err_cap, "invalid value for 'steam_build'");
            return false;
        }
        return true;
    }
    if (strcmp(key, "arch") == 0) {
        if (!text_parse_quoted_string(c, ps->db->arch, sizeof(ps->db->arch)) || ps->db->arch[0] == '\0') {
            set_err(ps->err_buf, ps->err_cap, "invalid value for 'arch'");
            return false;
        }
        return true;
    }
    if (strcmp(key, "anchors") == 0) {
        ps->seen_anchors = true;
        return parse_object(c, on_anchors_field, ps);
    }
    if (strcmp(key, "webpatch") == 0) {
        ps->seen_webpatch = true;
        return parse_object(c, on_webpatch_field, ps);
    }
    return skip_json_value(c);
}

static bool verify_parse_state(const ParseState *ps) {
    if (ps->db->schema_version != ANCHOR_SCHEMA_VERSION) {
        set_err(ps->err_buf, ps->err_cap, "missing key 'schema_version'");
        return false;
    }
    if (ps->db->steam_build[0] == '\0') { set_err(ps->err_buf, ps->err_cap, "missing key 'steam_build'"); return false; }
    if (ps->db->arch[0] == '\0') { set_err(ps->err_buf, ps->err_cap, "missing key 'arch'"); return false; }
    if (!ps->seen_anchors) { set_err(ps->err_buf, ps->err_cap, "missing key 'anchors'"); return false; }
    if (!ps->seen_compat_enable) { set_err(ps->err_buf, ps->err_cap, "missing key 'anchors.compat_enable'"); return false; }
    if (!ps->seen_oslist) { set_err(ps->err_buf, ps->err_cap, "missing key 'anchors.oslist_override'"); return false; }
    if (!ps->seen_compat_webui) { set_err(ps->err_buf, ps->err_cap, "missing key 'anchors.compat_webui'"); return false; }
    if (!ps->seen_terminate) { set_err(ps->err_buf, ps->err_cap, "missing key 'anchors.terminate_fallback'"); return false; }
    if (!ps->seen_webpatch) { set_err(ps->err_buf, ps->err_cap, "missing key 'webpatch'"); return false; }
    if (!ps->seen_webpatch_anchors) { set_err(ps->err_buf, ps->err_cap, "missing key 'webpatch.anchors'"); return false; }
    if (!ps->seen_webpatch_gate) { set_err(ps->err_buf, ps->err_cap, "missing key 'webpatch.gate_scan_back'"); return false; }
    return true;
}

bool anchor_db_parse_json(const char *json_text, AnchorDB *out, char *err_buf, size_t err_cap) {
    if (err_buf && err_cap > 0) err_buf[0] = '\0';
    if (!json_text || !out) {
        set_err(err_buf, err_cap, "invalid arguments");
        return false;
    }
    memset(out, 0, sizeof(*out));
    ParseState ps = { .db = out, .err_buf = err_buf, .err_cap = err_cap };
    TextCursor c = { .p = json_text };
    if (!parse_object(&c, on_root_field, &ps)) {
        set_err(err_buf, err_cap, "malformed JSON");
        return false;
    }
    return verify_parse_state(&ps);
}

bool anchor_db_load(const char *anchors_dir, const char *steam_build, AnchorDB *out, char *err_buf, size_t err_cap) {
    if (err_buf && err_cap > 0) err_buf[0] = '\0';
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    snprintf(out->steam_build, sizeof(out->steam_build), "%s", steam_build ? steam_build : "unknown");
    if (!anchors_dir || !steam_build || strcmp(steam_build, "unknown") == 0) {
        set_err(err_buf, err_cap, "unknown steam build");
        return false;
    }

    char path[768];
    snprintf(path, sizeof(path), "%s/%s.json", anchors_dir, steam_build);
    char *buf = enabler_read_file_bounded(path, ANCHOR_MAX_FILE_BYTES, NULL);
    if (!buf) {
        set_err(err_buf, err_cap, "anchor file not found");
        return false;
    }

    AnchorDB parsed;
    bool ok = anchor_db_parse_json(buf, &parsed, err_buf, err_cap);
    free(buf);
    if (!ok) return false;
    if (strcmp(parsed.steam_build, steam_build) != 0) {
        if (err_buf && err_cap > 0) {
            snprintf(err_buf, err_cap, "steam_build '%s' != '%s'", parsed.steam_build, steam_build);
        }
        return false;
    }
    parsed.validated = true;
    *out = parsed;
    return true;
}
