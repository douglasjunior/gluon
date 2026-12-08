#ifndef GLUON_ANCHOR_DB_H
#define GLUON_ANCHOR_DB_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define ANCHOR_STR_MAX        128
#define ANCHOR_SCHEMA_VERSION 2

enum {
    /* webpatch.anchors entries; each one is a bit in the webpatch masks. */
    WEBPATCH_ANCHOR_MAX = 8,
    /* webpatch.files entries. */
    WEBPATCH_FILE_MAX = 4,
    /* Size of the stack buffer the WebUI hook gives Steam's request constructor. */
    ANCHOR_WEBUI_REQ_STACK_MAX = 512,
    /* Slots of the minimal message vtable compat_webui builds for its notification. */
    ANCHOR_EMPTY_MSG_VTABLE_SLOTS = 16,
    /* Sanity limits that turn a typo in an anchor file into a load error. The Steam objects these
     * offsets point into are a few hundred bytes; libc++ strings are 24 bytes. */
    ANCHOR_MAX_STRUCT_OFFSET = 4096,
    ANCHOR_MAX_STRIDE = 4096,
    ANCHOR_MAX_CPP_STRING_BYTES = 64,
};

typedef struct {
    char string[ANCHOR_STR_MAX];
    uint32_t flag_offset;
    uint32_t prologue_scan_back;
    uint32_t flag_scan_window;
    uint32_t ctor_scan_back;
} CompatEnableAnchor;

typedef struct {
    char string[ANCHOR_STR_MAX];
    uint32_t prologue_scan_back;
    uint32_t caller_scan_window;
} OslistOverrideAnchor;

/* Build-pinned C++ layout constants that cannot be verified by ARM64 instruction decoding. */
typedef struct {
    uint32_t req_msg_stack_size;
    uint32_t req_invalid_offset;
    uint32_t msg_header_offset;
    uint32_t msg_type_offset;
    uint32_t msg_body_vec_bytes; /* size of the reply body vector object (CUtlVector) */

    uint32_t hdr_target_name_offset;
    uint32_t hdr_eresult_offset;
    uint32_t hdr_flags_offset;
    uint32_t hdr_flags_mask;

    uint32_t tools_vec_elems_offset;
    uint32_t tools_vec_count_offset;
    uint32_t tool_entry_stride;
    uint32_t tool_name_offset;
    uint32_t tool_display_name_offset;

    uint32_t map_nodes_offset;
    uint32_t map_count_offset;
    uint32_t map_node_stride;
    uint32_t map_node_key_offset;
    uint32_t map_node_val_offset;
    uint32_t mapping_name_offset;

    int32_t specify_priority;
    uint32_t vtable_type_name_slot;
    uint32_t vtable_byte_size_slot;
    uint32_t vtable_serialize_slot;
    uint32_t vtable_dtor_slot;
    uint32_t cpp_string_sso_flag_offset;
} CompatWebuiUnverifiedLayout;

typedef struct {
    char dispatch_string[ANCHOR_STR_MAX];
    char recvpkt_string[ANCHOR_STR_MAX];
    char broadcast_string[ANCHOR_STR_MAX];
    char specify_string[ANCHOR_STR_MAX];
    char async_send_string[ANCHOR_STR_MAX];
    char serialize_body_string[ANCHOR_STR_MAX];
    char tools_vec_string[ANCHOR_STR_MAX];
    char mappings_map_string[ANCHOR_STR_MAX];

    uint32_t dispatch_scan_back;
    uint32_t recvpkt_scan_back;
    uint32_t broadcast_scan_back;
    uint32_t specify_scan_back;
    uint32_t async_send_scan_back;
    uint32_t serialize_body_scan_back;

    uint32_t dispatch_helper_window;
    uint32_t dispatch_stack_offset;
    uint32_t reply_msg_type;
    uint32_t reply_alloc_size;
    uint32_t msg_body_vec_offset;
    uint32_t tools_vec_offset;
    uint32_t mappings_map_offset;

    CompatWebuiUnverifiedLayout unverified_layout;
} CompatWebuiAnchor;

typedef struct {
    char string[ANCHOR_STR_MAX];
    uint32_t prologue_scan_back;
    uint32_t step_scan_window;
    /* Bounds both the kill_timeout_ms mov scan and the branch_lookahead tail-call b scan within action_fn. */
    uint32_t action_scan_window;
    uint32_t kill_timeout_ms;
    uint32_t branch_lookahead;
} TerminateAnchor;

typedef struct {
    int schema_version;
    bool validated;
    char steam_build[64];
    char arch[32];

    CompatEnableAnchor compat_enable;
    OslistOverrideAnchor oslist_override;
    CompatWebuiAnchor compat_webui;
    TerminateAnchor terminate_fallback;

    /* steamui scripts that must contain every webpatch anchor (by file name). */
    char webpatch_files[WEBPATCH_FILE_MAX][ANCHOR_STR_MAX];
    size_t webpatch_file_count;
    char webpatch_anchors[WEBPATCH_ANCHOR_MAX][ANCHOR_STR_MAX];
    size_t webpatch_anchor_count;
    uint32_t webpatch_gate_scan_back;
    char webpatch_replacement[ANCHOR_STR_MAX];
} AnchorDB;

/* Parses an anchor file into a zeroed AnchorDB. Returns true only when every key of the schema is present and
 * every value is in range; otherwise writes the first problem, naming its key, to err (if non-NULL). */
bool anchor_db_parse_json(const char *json_text, AnchorDB *out, char *err, size_t err_cap);

/* anchor_db_parse_json on the contents of the file at path. */
bool anchor_db_read_file(const char *path, AnchorDB *out, char *err, size_t err_cap);

/* Loads <anchors_dir>/<steam_build>.json and sets out->validated when it parses and names that build. On failure out
 * is zeroed (validated is false) and the reason is written to err (if non-NULL). */
bool anchor_db_load(const char *anchors_dir, const char *steam_build, AnchorDB *out, char *err, size_t err_cap);

#endif
