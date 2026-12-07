#include "locator/anchor_db.h"

#include "core/enabler_io.h"
#include "core/enabler_text.h"

#include <ctype.h>
#include <limits.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    ANCHOR_MAX_FILE_BYTES = 1024 * 1024,
    ANCHOR_KEY_MAX = 64,
    ANCHOR_PATH_MAX = 192,
    ANCHOR_MAX_OBJECT_FIELDS = 32,
};

/* ---- Schema ------------------------------------------------------------------------------------------------ */

typedef enum {
    FIELD_U32,         /* unsigned 32-bit number, not zero */
    FIELD_U32_OR_ZERO, /* unsigned 32-bit number; zero is the offset of a structure's first member */
    FIELD_I32,
    FIELD_STRING,      /* non-empty string */
    FIELD_STRING_LIST, /* non-empty array of non-empty strings */
    FIELD_OBJECT,
    FIELD_EXACT_INT,    /* a number that must equal exact_int */
    FIELD_EXACT_STRING, /* a string that must equal exact_string */
} FieldKind;

typedef struct Field {
    const char *key;
    FieldKind kind;
    size_t offset;              /* destination inside AnchorDB */
    size_t capacity;            /* FIELD_STRING: bytes; FIELD_STRING_LIST: entries */
    size_t count_offset;        /* FIELD_STRING_LIST: where the number of entries goes */
    const struct Field *fields; /* FIELD_OBJECT */
    size_t field_count;
    long exact_int;
    const char *exact_string;
} Field;

#define DB(member) offsetof(AnchorDB, member)
#define U32(key, member) {key, FIELD_U32, DB(member), 0, 0, NULL, 0, 0, NULL}
#define U32_OR_ZERO(key, member) {key, FIELD_U32_OR_ZERO, DB(member), 0, 0, NULL, 0, 0, NULL}
#define I32(key, member) {key, FIELD_I32, DB(member), 0, 0, NULL, 0, 0, NULL}
#define STR(key, member) {key, FIELD_STRING, DB(member), sizeof(((AnchorDB *)0)->member), 0, NULL, 0, 0, NULL}
#define STR_LIST(key, member, count_member, max) \
    {key, FIELD_STRING_LIST, DB(member), max, DB(count_member), NULL, 0, 0, NULL}
#define OBJECT(key, table) {key, FIELD_OBJECT, 0, 0, 0, table, sizeof(table) / sizeof((table)[0]), 0, NULL}

static const Field k_compat_enable[] = {
    STR("string", compat_enable.string),
    U32("flag_offset", compat_enable.flag_offset),
    U32("prologue_scan_back", compat_enable.prologue_scan_back),
    U32("flag_scan_window", compat_enable.flag_scan_window),
    U32("ctor_scan_back", compat_enable.ctor_scan_back),
};

static const Field k_oslist_override[] = {
    STR("string", oslist_override.string),
    U32("prologue_scan_back", oslist_override.prologue_scan_back),
    U32("caller_scan_window", oslist_override.caller_scan_window),
};

#define LAYOUT(member) compat_webui.unverified_layout.member
static const Field k_unverified_layout[] = {
    U32("req_msg_stack_size", LAYOUT(req_msg_stack_size)),
    U32("req_invalid_offset", LAYOUT(req_invalid_offset)),
    U32("msg_header_offset", LAYOUT(msg_header_offset)),
    U32("msg_type_offset", LAYOUT(msg_type_offset)),
    U32("msg_body_vec_bytes", LAYOUT(msg_body_vec_bytes)),
    U32("hdr_target_name_offset", LAYOUT(hdr_target_name_offset)),
    U32("hdr_eresult_offset", LAYOUT(hdr_eresult_offset)),
    U32("hdr_flags_offset", LAYOUT(hdr_flags_offset)),
    U32("hdr_flags_mask", LAYOUT(hdr_flags_mask)),
    U32_OR_ZERO("tools_vec_elems_offset", LAYOUT(tools_vec_elems_offset)),
    U32("tools_vec_count_offset", LAYOUT(tools_vec_count_offset)),
    U32("tool_entry_stride", LAYOUT(tool_entry_stride)),
    U32("tool_name_offset", LAYOUT(tool_name_offset)),
    U32("tool_display_name_offset", LAYOUT(tool_display_name_offset)),
    U32("map_nodes_offset", LAYOUT(map_nodes_offset)),
    U32("map_count_offset", LAYOUT(map_count_offset)),
    U32("map_node_stride", LAYOUT(map_node_stride)),
    U32_OR_ZERO("map_node_key_offset", LAYOUT(map_node_key_offset)),
    U32("map_node_val_offset", LAYOUT(map_node_val_offset)),
    U32_OR_ZERO("mapping_name_offset", LAYOUT(mapping_name_offset)),
    I32("specify_priority", LAYOUT(specify_priority)),
    U32("vtable_type_name_slot", LAYOUT(vtable_type_name_slot)),
    U32("vtable_byte_size_slot", LAYOUT(vtable_byte_size_slot)),
    U32("vtable_serialize_slot", LAYOUT(vtable_serialize_slot)),
    U32("vtable_dtor_slot", LAYOUT(vtable_dtor_slot)),
    U32("cpp_string_sso_flag_offset", LAYOUT(cpp_string_sso_flag_offset)),
};

static const Field k_compat_webui[] = {
    STR("dispatch_string", compat_webui.dispatch_string),
    STR("recvpkt_string", compat_webui.recvpkt_string),
    STR("broadcast_string", compat_webui.broadcast_string),
    STR("specify_string", compat_webui.specify_string),
    STR("async_send_string", compat_webui.async_send_string),
    STR("serialize_body_string", compat_webui.serialize_body_string),
    STR("tools_vec_string", compat_webui.tools_vec_string),
    STR("mappings_map_string", compat_webui.mappings_map_string),
    U32("dispatch_scan_back", compat_webui.dispatch_scan_back),
    U32("recvpkt_scan_back", compat_webui.recvpkt_scan_back),
    U32("broadcast_scan_back", compat_webui.broadcast_scan_back),
    U32("specify_scan_back", compat_webui.specify_scan_back),
    U32("async_send_scan_back", compat_webui.async_send_scan_back),
    U32("serialize_body_scan_back", compat_webui.serialize_body_scan_back),
    U32("dispatch_helper_window", compat_webui.dispatch_helper_window),
    U32("dispatch_stack_offset", compat_webui.dispatch_stack_offset),
    U32("reply_msg_type", compat_webui.reply_msg_type),
    U32("reply_alloc_size", compat_webui.reply_alloc_size),
    U32("msg_body_vec_offset", compat_webui.msg_body_vec_offset),
    U32("tools_vec_offset", compat_webui.tools_vec_offset),
    U32("mappings_map_offset", compat_webui.mappings_map_offset),
    OBJECT("unverified_layout", k_unverified_layout),
};

static const Field k_terminate_fallback[] = {
    STR("string", terminate_fallback.string),
    U32("prologue_scan_back", terminate_fallback.prologue_scan_back),
    U32("step_scan_window", terminate_fallback.step_scan_window),
    U32("action_scan_window", terminate_fallback.action_scan_window),
    U32("kill_timeout_ms", terminate_fallback.kill_timeout_ms),
    U32("branch_lookahead", terminate_fallback.branch_lookahead),
};

static const Field k_anchors[] = {
    OBJECT("compat_enable", k_compat_enable),
    OBJECT("oslist_override", k_oslist_override),
    OBJECT("compat_webui", k_compat_webui),
    OBJECT("terminate_fallback", k_terminate_fallback),
};

static const Field k_webpatch[] = {
    STR_LIST("files", webpatch_files, webpatch_file_count, WEBPATCH_FILE_MAX),
    STR_LIST("anchors", webpatch_anchors, webpatch_anchor_count, WEBPATCH_ANCHOR_MAX),
    U32("gate_scan_back", webpatch_gate_scan_back),
    STR("replacement", webpatch_replacement),
};

static const Field k_root[] = {
    {"schema_version", FIELD_EXACT_INT, DB(schema_version), 0, 0, NULL, 0, ANCHOR_SCHEMA_VERSION, NULL},
    STR("steam_build", steam_build),
    {"arch", FIELD_EXACT_STRING, DB(arch), sizeof(((AnchorDB *)0)->arch), 0, NULL, 0, 0, "arm64"},
    OBJECT("anchors", k_anchors),
    OBJECT("webpatch", k_webpatch),
};

/* ---- Parser ------------------------------------------------------------------------------------------------ */

typedef struct {
    TextCursor cursor;
    uint8_t *db;
    char *err;
    size_t err_cap;
    bool failed;
} Parser;

/* Records the first problem only: later ones are consequences of it. */
static bool fail(Parser *p, const char *fmt, const char *path) {
    if (!p->failed) {
        p->failed = true;
        if (p->err && p->err_cap > 0) snprintf(p->err, p->err_cap, fmt, path);
    }
    return false;
}

static void join_path(char *out, const char *parent, const char *key) {
    snprintf(out, ANCHOR_PATH_MAX, parent[0] != '\0' ? "%s.%s" : "%s%s", parent, key);
}

static bool expect(Parser *p, char ch) {
    text_skip_ws(&p->cursor);
    if (*p->cursor.p != ch) return false;
    p->cursor.p++;
    return true;
}

static bool parse_long(Parser *p, long *out) {
    text_skip_ws(&p->cursor);
    char *end = NULL;
    long v = strtol(p->cursor.p, &end, 10);
    if (end == p->cursor.p) return false;
    p->cursor.p = end;
    *out = v;
    return true;
}

static bool skip_value(Parser *p);

static bool skip_container(Parser *p, char close) {
    if (expect(p, close)) return true;
    do {
        if (close == '}' && (!text_parse_quoted_string(&p->cursor, NULL, 0) || !expect(p, ':'))) return false;
        if (!skip_value(p)) return false;
    } while (expect(p, ','));
    return expect(p, close);
}

static bool skip_value(Parser *p) {
    text_skip_ws(&p->cursor);
    const char *s = p->cursor.p;
    long ignored;
    if (*s == '"') return text_parse_quoted_string(&p->cursor, NULL, 0);
    if (*s == '{' || *s == '[') {
        p->cursor.p++;
        return skip_container(p, *s == '{' ? '}' : ']');
    }
    if (*s == '-' || isdigit((unsigned char)*s)) return parse_long(p, &ignored);
    static const char *const k_words[] = {"true", "false", "null"};
    for (size_t i = 0; i < sizeof(k_words) / sizeof(k_words[0]); i++) {
        size_t len = strlen(k_words[i]);
        if (strncmp(s, k_words[i], len) == 0) {
            p->cursor.p += len;
            return true;
        }
    }
    return false;
}

static bool parse_string(Parser *p, char *dst, size_t cap) {
    text_skip_ws(&p->cursor);
    return text_parse_quoted_string(&p->cursor, dst, cap) && dst[0] != '\0';
}

static bool parse_string_list(Parser *p, const Field *f, const char *path) {
    char (*entries)[ANCHOR_STR_MAX] = (char (*)[ANCHOR_STR_MAX])(p->db + f->offset);
    size_t *count = (size_t *)(p->db + f->count_offset);
    *count = 0;
    if (!expect(p, '[')) return fail(p, "invalid value for '%s'", path);
    do {
        if (*count == f->capacity) return fail(p, "too many entries in '%s'", path);
        if (!parse_string(p, entries[*count], ANCHOR_STR_MAX)) return fail(p, "invalid value for '%s'", path);
        (*count)++;
    } while (expect(p, ','));
    return expect(p, ']') || fail(p, "invalid value for '%s'", path);
}

static bool parse_number(Parser *p, const Field *f, const char *path) {
    long v;
    if (!parse_long(p, &v)) return fail(p, "invalid value for '%s'", path);
    bool in_range;
    switch (f->kind) {
    case FIELD_EXACT_INT: in_range = v == f->exact_int; break;
    case FIELD_I32: in_range = v >= INT32_MIN && v <= INT32_MAX; break;
    case FIELD_U32_OR_ZERO: in_range = v >= 0 && v <= (long)UINT32_MAX; break;
    default: in_range = v > 0 && v <= (long)UINT32_MAX; break;
    }
    if (!in_range) return fail(p, "invalid value for '%s'", path);
    if (f->kind == FIELD_EXACT_INT || f->kind == FIELD_I32) {
        *(int32_t *)(p->db + f->offset) = (int32_t)v;
    } else {
        *(uint32_t *)(p->db + f->offset) = (uint32_t)v;
    }
    return true;
}

static bool parse_object(Parser *p, const Field *fields, size_t count, const char *path);

static bool parse_field(Parser *p, const Field *f, const char *path) {
    char *dst = (char *)(p->db + f->offset);
    switch (f->kind) {
    case FIELD_OBJECT:
        return parse_object(p, f->fields, f->field_count, path);
    case FIELD_STRING_LIST:
        return parse_string_list(p, f, path);
    case FIELD_STRING:
        return parse_string(p, dst, f->capacity) || fail(p, "invalid value for '%s'", path);
    case FIELD_EXACT_STRING:
        if (!parse_string(p, dst, f->capacity)) return fail(p, "invalid value for '%s'", path);
        return strcmp(dst, f->exact_string) == 0 || fail(p, "unsupported value for '%s'", path);
    default:
        return parse_number(p, f, path);
    }
}

/* Parses one object of the schema; unknown keys are skipped, every schema key is required. */
static bool parse_object(Parser *p, const Field *fields, size_t count, const char *path) {
    bool seen[ANCHOR_MAX_OBJECT_FIELDS] = {false};
    if (!expect(p, '{')) return fail(p, "malformed object '%s'", path);
    if (!expect(p, '}')) {
        do {
            char key[ANCHOR_KEY_MAX];
            text_skip_ws(&p->cursor);
            if (!text_parse_quoted_string(&p->cursor, key, sizeof(key)) || !expect(p, ':')) {
                return fail(p, "malformed object '%s'", path);
            }
            size_t i = 0;
            while (i < count && strcmp(fields[i].key, key) != 0) i++;
            char child[ANCHOR_PATH_MAX];
            join_path(child, path, key);
            bool ok = i < count ? parse_field(p, &fields[i], child) : skip_value(p);
            if (!ok) return fail(p, "malformed object '%s'", path);
            if (i < count) seen[i] = true;
        } while (expect(p, ','));
        if (!expect(p, '}')) return fail(p, "malformed object '%s'", path);
    }
    for (size_t i = 0; i < count; i++) {
        if (!seen[i]) {
            char child[ANCHOR_PATH_MAX];
            join_path(child, path, fields[i].key);
            return fail(p, "missing key '%s'", child);
        }
    }
    return true;
}

/* ---- Cross-field checks ------------------------------------------------------------------------------------ */

typedef struct {
    const char *key;
    uint64_t end;   /* offset plus size of what is read or written there */
    uint64_t limit; /* size of the object it lives in */
} Extent;

static bool check_extents(Parser *p, const char *path, const Extent *extents, size_t count) {
    for (size_t i = 0; i < count; i++) {
        if (extents[i].end > extents[i].limit) {
            char child[ANCHOR_PATH_MAX];
            join_path(child, path, extents[i].key);
            return fail(p, "out of range value for '%s'", child);
        }
    }
    return true;
}

static bool check_vtable_slots(Parser *p, const CompatWebuiUnverifiedLayout *ul, const char *path) {
    const struct {
        const char *key;
        uint32_t slot;
    } slots[] = {
        {"vtable_type_name_slot", ul->vtable_type_name_slot},
        {"vtable_byte_size_slot", ul->vtable_byte_size_slot},
        {"vtable_serialize_slot", ul->vtable_serialize_slot},
        {"vtable_dtor_slot", ul->vtable_dtor_slot},
    };
    for (size_t i = 0; i < sizeof(slots) / sizeof(slots[0]); i++) {
        char child[ANCHOR_PATH_MAX];
        join_path(child, path, slots[i].key);
        if (slots[i].slot >= ANCHOR_EMPTY_MSG_VTABLE_SLOTS) return fail(p, "out of range value for '%s'", child);
        for (size_t j = 0; j < i; j++) {
            if (slots[i].slot == slots[j].slot) return fail(p, "duplicate value for '%s'", child);
        }
    }
    return true;
}

/* The WebUI hook reads and writes Steam objects at these offsets, so each one must lie inside its object. */
static bool check_compat_webui(Parser *p, const CompatWebuiAnchor *w) {
    const CompatWebuiUnverifiedLayout *ul = &w->unverified_layout;
    const uint64_t ptr = sizeof(void *);
    const uint64_t u32 = sizeof(uint32_t);
    const Extent reply[] = {
        /* The vector setter writes the whole vector object inside the reply allocation. */
        {"msg_body_vec_offset + unverified_layout.msg_body_vec_bytes",
         (uint64_t)w->msg_body_vec_offset + ul->msg_body_vec_bytes, w->reply_alloc_size},
    };
    const Extent layout[] = {
        {"req_msg_stack_size", ul->req_msg_stack_size, ANCHOR_WEBUI_REQ_STACK_MAX},
        {"req_invalid_offset", (uint64_t)ul->req_invalid_offset + 1, ul->req_msg_stack_size},
        {"msg_header_offset", (uint64_t)ul->msg_header_offset + ptr, ul->req_msg_stack_size},
        {"msg_header_offset", (uint64_t)ul->msg_header_offset + ptr, w->reply_alloc_size},
        {"msg_type_offset", (uint64_t)ul->msg_type_offset + u32, w->reply_alloc_size},
        {"hdr_target_name_offset", ul->hdr_target_name_offset, ANCHOR_MAX_STRUCT_OFFSET},
        {"hdr_eresult_offset", ul->hdr_eresult_offset, ANCHOR_MAX_STRUCT_OFFSET},
        {"hdr_flags_offset", ul->hdr_flags_offset, ANCHOR_MAX_STRUCT_OFFSET},
        {"tools_vec_elems_offset", ul->tools_vec_elems_offset, ANCHOR_MAX_STRUCT_OFFSET},
        {"tools_vec_count_offset", ul->tools_vec_count_offset, ANCHOR_MAX_STRUCT_OFFSET},
        {"tool_entry_stride", ul->tool_entry_stride, ANCHOR_MAX_STRIDE},
        {"tool_entry_stride", ptr, ul->tool_entry_stride},
        {"tool_name_offset", (uint64_t)ul->tool_name_offset + ptr, ul->tool_entry_stride},
        {"tool_display_name_offset", (uint64_t)ul->tool_display_name_offset + ptr, ul->tool_entry_stride},
        {"map_nodes_offset", ul->map_nodes_offset, ANCHOR_MAX_STRUCT_OFFSET},
        {"map_count_offset", ul->map_count_offset, ANCHOR_MAX_STRUCT_OFFSET},
        {"map_node_stride", ul->map_node_stride, ANCHOR_MAX_STRIDE},
        {"map_node_stride", ptr, ul->map_node_stride},
        {"map_node_key_offset", (uint64_t)ul->map_node_key_offset + u32, ul->map_node_stride},
        {"map_node_val_offset", (uint64_t)ul->map_node_val_offset + ptr, ul->map_node_stride},
        {"mapping_name_offset", ul->mapping_name_offset, ANCHOR_MAX_STRUCT_OFFSET},
        {"cpp_string_sso_flag_offset", (uint64_t)ul->cpp_string_sso_flag_offset + 1, ANCHOR_MAX_CPP_STRING_BYTES},
    };
    const char *layout_path = "anchors.compat_webui.unverified_layout";
    return check_extents(p, "anchors.compat_webui", reply, sizeof(reply) / sizeof(reply[0])) &&
           check_extents(p, layout_path, layout, sizeof(layout) / sizeof(layout[0])) &&
           check_vtable_slots(p, ul, layout_path);
}

/* ---- Entry points ------------------------------------------------------------------------------------------ */

bool anchor_db_parse_json(const char *json_text, AnchorDB *out, char *err_buf, size_t err_cap) {
    if (err_buf && err_cap > 0) err_buf[0] = '\0';
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    Parser p = {.cursor = {.p = json_text ? json_text : ""}, .db = (uint8_t *)out, .err = err_buf, .err_cap = err_cap};
    if (!json_text) return fail(&p, "%s", "invalid arguments");
    return parse_object(&p, k_root, sizeof(k_root) / sizeof(k_root[0]), "") && check_compat_webui(&p, &out->compat_webui);
}

bool anchor_db_load(const char *anchors_dir, const char *steam_build, AnchorDB *out, char *err_buf, size_t err_cap) {
    if (err_buf && err_cap > 0) err_buf[0] = '\0';
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    snprintf(out->steam_build, sizeof(out->steam_build), "%s", steam_build ? steam_build : "unknown");
    if (!anchors_dir || !steam_build || strcmp(steam_build, "unknown") == 0) {
        if (err_buf && err_cap > 0) snprintf(err_buf, err_cap, "unknown steam build");
        return false;
    }

    char path[768];
    snprintf(path, sizeof(path), "%s/%s.json", anchors_dir, steam_build);
    char *text = enabler_read_file_bounded(path, ANCHOR_MAX_FILE_BYTES, NULL);
    if (!text) {
        if (err_buf && err_cap > 0) snprintf(err_buf, err_cap, "anchor file not found");
        return false;
    }
    AnchorDB parsed;
    bool ok = anchor_db_parse_json(text, &parsed, err_buf, err_cap);
    free(text);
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
