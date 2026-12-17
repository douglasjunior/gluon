#include "locator/anchor_db.h"

#include "core/enabler_io.h"
#include "core/enabler_text.h"
#include "locator/macho_identity.h"

#include <ctype.h>
#include <dirent.h>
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
    FIELD_UUID,         /* a MachoUuid in its upper-case text form */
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

#define DB(member)             offsetof(AnchorDB, member)
#define MEMBER_SIZE(member)    sizeof(((AnchorDB *)0)->member)
#define U32(k, member)         {.key = (k), .kind = FIELD_U32, .offset = DB(member)}
#define U32_OR_ZERO(k, member) {.key = (k), .kind = FIELD_U32_OR_ZERO, .offset = DB(member)}
#define I32(k, member)         {.key = (k), .kind = FIELD_I32, .offset = DB(member)}
#define STR(k, member)         {.key = (k), .kind = FIELD_STRING, .offset = DB(member), .capacity = MEMBER_SIZE(member)}
#define STR_LIST(k, member, count_member, max)                                                                         \
    {.key = (k), .kind = FIELD_STRING_LIST, .offset = DB(member), .capacity = (max), .count_offset = DB(count_member)}
#define UUID(k, member)             {.key = (k), .kind = FIELD_UUID, .offset = DB(member)}
#define EXACT_INT(k, member, value) {.key = (k), .kind = FIELD_EXACT_INT, .offset = DB(member), .exact_int = (value)}
#define EXACT_STR(k, member, value)                                                                                    \
    {.key = (k),                                                                                                       \
     .kind = FIELD_EXACT_STRING,                                                                                       \
     .offset = DB(member),                                                                                             \
     .capacity = MEMBER_SIZE(member),                                                                                  \
     .exact_string = (value)}
#define FIELD_COUNT(table) (sizeof(table) / sizeof((table)[0]))
#define OBJECT(k, table)   {.key = (k), .kind = FIELD_OBJECT, .fields = (table), .field_count = FIELD_COUNT(table)}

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

static const Field k_ceg_extract[] = {
    STR("stub_string", ceg_extract.stub_string),
    STR("job_string", ceg_extract.job_string),
    U32("stub_scan_back", ceg_extract.stub_scan_back),
    U32("stub_scan_window", ceg_extract.stub_scan_window),
    U32("job_scan_window", ceg_extract.job_scan_window),
    U32("path_offset", ceg_extract.path_offset),
    U32("appid_offset", ceg_extract.appid_offset),
    U32("guid_drm_offset", ceg_extract.guid_drm_offset),
    U32("guid_split_offset", ceg_extract.guid_split_offset),
    U32("guid_merge_offset", ceg_extract.guid_merge_offset),
    STR("ctor_string", ceg_extract.ctor_string),
    U32("ctor_scan_window", ceg_extract.ctor_scan_window),
    U32("flags_offset", ceg_extract.flags_offset),
    U32("native_flags", ceg_extract.native_flags),
    U32("compat_flags", ceg_extract.compat_flags),
};

static const Field k_ceg_servicecall_unverified[] = {
    U32("result_failed", ceg_servicecall.unverified_layout.result_failed),
};

static const Field k_ceg_servicecall[] = {
    STR("add_string", ceg_servicecall.add_string),
    STR("call_string", ceg_servicecall.call_string),
    U32("add_scan_back", ceg_servicecall.add_scan_back),
    U32("call_scan_back", ceg_servicecall.call_scan_back),
    U32("call_scan_window", ceg_servicecall.call_scan_window),
    U32("in_size_arg_offset", ceg_servicecall.in_size_arg_offset),
    U32("out_arg_offset", ceg_servicecall.out_arg_offset),
    U32("out_size_arg_offset", ceg_servicecall.out_size_arg_offset),
    U32("alloc_slot_offset", ceg_servicecall.alloc_slot_offset),
    U32("result_ok", ceg_servicecall.result_ok),
    U32("result_too_large", ceg_servicecall.result_too_large),
    STR("work_item_string", ceg_servicecall.work_item_string),
    U32("work_scan_window", ceg_servicecall.work_scan_window),
    U32("work_flags_offset", ceg_servicecall.work_flags_offset),
    U32_OR_ZERO("compat_call_bit", ceg_servicecall.compat_call_bit),
    OBJECT("unverified_layout", k_ceg_servicecall_unverified),
};

static const Field k_anchors[] = {
    OBJECT("compat_enable", k_compat_enable), OBJECT("oslist_override", k_oslist_override),
    OBJECT("compat_webui", k_compat_webui),   OBJECT("terminate_fallback", k_terminate_fallback),
    OBJECT("ceg_extract", k_ceg_extract),     OBJECT("ceg_servicecall", k_ceg_servicecall),
};

static const Field k_webpatch[] = {
    STR_LIST("files", webpatch_files, webpatch_file_count, WEBPATCH_FILE_MAX),
    STR_LIST("anchors", webpatch_anchors, webpatch_anchor_count, WEBPATCH_ANCHOR_MAX),
    U32("gate_scan_back", webpatch_gate_scan_back),
    STR("replacement", webpatch_replacement),
};

static const Field k_root[] = {
    EXACT_INT("schema_version", schema_version, ANCHOR_SCHEMA_VERSION),
    STR("steam_build", steam_build),
    UUID("steamclient_uuid", steamclient_uuid),
    EXACT_STR("arch", arch, "arm64"),
    OBJECT("anchors", k_anchors),
    OBJECT("webpatch", k_webpatch),
};

/* parse_object tracks the keys it has seen per object in a fixed array. */
#define CHECK_FIELD_COUNT(table) _Static_assert(FIELD_COUNT(table) <= ANCHOR_MAX_OBJECT_FIELDS, #table " too large")
CHECK_FIELD_COUNT(k_compat_enable);
CHECK_FIELD_COUNT(k_oslist_override);
CHECK_FIELD_COUNT(k_unverified_layout);
CHECK_FIELD_COUNT(k_compat_webui);
CHECK_FIELD_COUNT(k_terminate_fallback);
CHECK_FIELD_COUNT(k_ceg_extract);
CHECK_FIELD_COUNT(k_ceg_servicecall);
CHECK_FIELD_COUNT(k_anchors);
CHECK_FIELD_COUNT(k_webpatch);
CHECK_FIELD_COUNT(k_root);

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

static bool parse_uuid(Parser *p, const Field *f, const char *path) {
    char text[MACHO_UUID_TEXT_BYTES];
    text_skip_ws(&p->cursor);
    if (!text_parse_quoted_string(&p->cursor, text, sizeof(text)) ||
        !macho_uuid_parse(text, (MachoUuid *)(void *)(p->db + f->offset))) {
        return fail(p, "invalid value for '%s'", path);
    }
    return true;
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
    case FIELD_EXACT_INT:
        in_range = v == f->exact_int;
        break;
    case FIELD_I32:
        in_range = v >= INT32_MIN && v <= INT32_MAX;
        break;
    case FIELD_U32_OR_ZERO:
        in_range = v >= 0 && v <= (long)UINT32_MAX;
        break;
    default:
        in_range = v > 0 && v <= (long)UINT32_MAX;
        break;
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
    case FIELD_UUID:
        return parse_uuid(p, f, path);
    case FIELD_EXACT_STRING:
        if (!parse_string(p, dst, f->capacity)) return fail(p, "invalid value for '%s'", path);
        return strcmp(dst, f->exact_string) == 0 || fail(p, "unsupported value for '%s'", path);
    default:
        return parse_number(p, f, path);
    }
}

static bool malformed(Parser *p, const char *path) {
    return path[0] ? fail(p, "malformed object '%s'", path) : fail(p, "%s", "malformed JSON");
}

/* Parses one object of the schema; unknown keys are skipped, every schema key is required. */
static bool parse_object(Parser *p, const Field *fields, size_t count, const char *path) {
    bool seen[ANCHOR_MAX_OBJECT_FIELDS] = {false};
    if (!expect(p, '{')) return malformed(p, path);
    if (!expect(p, '}')) {
        do {
            char key[ANCHOR_KEY_MAX];
            text_skip_ws(&p->cursor);
            if (!text_parse_quoted_string(&p->cursor, key, sizeof(key)) || !expect(p, ':')) {
                return malformed(p, path);
            }
            size_t i = 0;
            while (i < count && strcmp(fields[i].key, key) != 0) i++;
            char child[ANCHOR_PATH_MAX];
            join_path(child, path, key);
            bool ok = i < count ? parse_field(p, &fields[i], child) : skip_value(p);
            if (!ok) return malformed(p, path);
            if (i < count) seen[i] = true;
        } while (expect(p, ','));
        if (!expect(p, '}')) return malformed(p, path);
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
        {"vtable_serialize_slot", ul->vtable_serialize_slot},
        {"vtable_dtor_slot", ul->vtable_dtor_slot},
    };
    for (size_t i = 0; i < FIELD_COUNT(slots); i++) {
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
    return check_extents(p, "anchors.compat_webui", reply, FIELD_COUNT(reply)) &&
           check_extents(p, layout_path, layout, FIELD_COUNT(layout)) && check_vtable_slots(p, ul, layout_path);
}

/* The CEG hook reads the path and app id and writes the three GUIDs at these offsets of Steam's job object. */
static bool check_ceg_extract(Parser *p, const CegExtractAnchor *c) {
    enum { GUID_BYTES = 16 };
    const Extent job[] = {
        {"path_offset", (uint64_t)c->path_offset + sizeof(void *), ANCHOR_MAX_STRUCT_OFFSET},
        {"appid_offset", (uint64_t)c->appid_offset + sizeof(uint32_t), ANCHOR_MAX_STRUCT_OFFSET},
        {"guid_drm_offset", (uint64_t)c->guid_drm_offset + GUID_BYTES, ANCHOR_MAX_STRUCT_OFFSET},
        {"guid_split_offset", (uint64_t)c->guid_split_offset + GUID_BYTES, ANCHOR_MAX_STRUCT_OFFSET},
        {"guid_merge_offset", (uint64_t)c->guid_merge_offset + GUID_BYTES, ANCHOR_MAX_STRUCT_OFFSET},
        {"flags_offset", (uint64_t)c->flags_offset + sizeof(uint32_t), ANCHOR_MAX_STRUCT_OFFSET},
    };
    return check_extents(p, "anchors.ceg_extract", job, FIELD_COUNT(job));
}

/* ---- Entry points ------------------------------------------------------------------------------------------ */

static void set_error(char *err, size_t err_cap, const char *fmt, const char *arg) {
    if (err && err_cap > 0) snprintf(err, err_cap, fmt, arg);
}

bool anchor_db_parse_json(const char *json_text, AnchorDB *out, char *err, size_t err_cap) {
    set_error(err, err_cap, "%s", "");
    memset(out, 0, sizeof(*out));
    Parser p = {.cursor = {.p = json_text}, .db = (uint8_t *)out, .err = err, .err_cap = err_cap};
    if (parse_object(&p, k_root, FIELD_COUNT(k_root), "") && check_compat_webui(&p, &out->compat_webui) &&
        check_ceg_extract(&p, &out->ceg_extract)) {
        return true;
    }
    memset(out, 0, sizeof(*out));
    return false;
}

bool anchor_db_read_file(const char *path, AnchorDB *out, char *err, size_t err_cap) {
    char *text = enabler_read_file_bounded(path, ANCHOR_MAX_FILE_BYTES, NULL);
    if (!text) {
        memset(out, 0, sizeof(*out));
        set_error(err, err_cap, "cannot read %s", path);
        return false;
    }
    bool ok = anchor_db_parse_json(text, out, err, err_cap);
    free(text);
    return ok;
}

/* Reads one candidate file of the folder; true when it parses and is for steamclient_uuid. */
static bool candidate_matches(const char *dir, const char *name, const MachoUuid *steamclient_uuid, AnchorDB *out) {
    char path[PATH_MAX];
    if (snprintf(path, sizeof(path), "%s/%s", dir, name) >= (int)sizeof(path)) return false;
    char ignored[192];
    return anchor_db_read_file(path, out, ignored, sizeof(ignored)) &&
           macho_uuid_equal(&out->steamclient_uuid, steamclient_uuid);
}

static int compare_names(const void *a, const void *b) {
    return strcmp(*(const char *const *)a, *(const char *const *)b);
}

/* The names of the *.json files of dir, sorted; the caller frees each name and the array. */
static char **list_json_files(const char *dir, size_t *count) {
    *count = 0;
    DIR *d = opendir(dir);
    if (!d) return NULL;
    size_t cap = 0;
    char **names = NULL;
    struct dirent *e;
    while ((e = readdir(d)) != NULL) {
        size_t len = strlen(e->d_name);
        if (len <= strlen(".json") || strcmp(e->d_name + len - strlen(".json"), ".json") != 0) continue;
        if (*count == cap) {
            size_t new_cap = cap ? cap * 2 : 16;
            char **grown = realloc(names, new_cap * sizeof(*names));
            if (!grown) break;
            names = grown;
            cap = new_cap;
        }
        char *copy = strdup(e->d_name);
        if (!copy) break;
        names[(*count)++] = copy;
    }
    closedir(d);
    if (names) qsort(names, *count, sizeof(*names), compare_names);
    return names;
}

bool anchor_db_find(const char *anchors_dir, const MachoUuid *steamclient_uuid, AnchorDB *out, char *err,
                    size_t err_cap) {
    memset(out, 0, sizeof(*out));
    size_t count = 0;
    char **names = list_json_files(anchors_dir, &count);
    AnchorDB found = {0};
    size_t matches = 0;
    for (size_t i = 0; i < count; i++) {
        AnchorDB candidate;
        if (candidate_matches(anchors_dir, names[i], steamclient_uuid, &candidate)) {
            if (matches == 0) found = candidate;
            matches++;
        }
        free(names[i]);
    }
    free(names);
    if (matches > 1) {
        set_error(err, err_cap, "%s", "two anchor files for one steamclient.dylib");
        return false;
    }
    if (matches == 0) {
        char text[MACHO_UUID_TEXT_BYTES];
        macho_uuid_format(steamclient_uuid, text);
        if (err && err_cap > 0) {
            snprintf(err, err_cap, "no anchor file in %s is for steamclient.dylib %s", anchors_dir, text);
        }
        return false;
    }
    found.validated = true;
    *out = found;
    return true;
}
