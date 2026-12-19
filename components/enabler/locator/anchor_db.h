#ifndef GLUON_ANCHOR_DB_H
#define GLUON_ANCHOR_DB_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "locator/macho_identity.h"

#define ANCHOR_STR_MAX        128
#define ANCHOR_SCHEMA_VERSION 4

enum {
    /* webpatch.anchors entries; each one is a bit in the webpatch masks. */
    WEBPATCH_ANCHOR_MAX = 8,
    /* webpatch.files entries. */
    WEBPATCH_FILE_MAX = 4,
    /* Entries of each native_build_check string list. */
    NATIVE_BUILD_STRINGS_MAX = 4,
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
    uint32_t prologue_scan_back;
    uint32_t flag_scan_window;
    uint32_t ctor_scan_back;
} CompatEnableAnchor;

typedef struct {
    char string[ANCHOR_STR_MAX];
    uint32_t prologue_scan_back;
    uint32_t caller_scan_window;
} OslistOverrideAnchor;

/* native_build_check (ADR 0064): Steam's check of whether an app runs natively on this platform, found among the
 * functions the invalid-platform tracking calls, and Steam's check of whether an app's build supports an OS type. */
typedef struct {
    /* Each invalid-platform tracking function names itself in its logs; they are the only callers that ask the
     * platform check about the app's macOS build, within tracking_scan_window bytes of their start. */
    char tracking_strings[NATIVE_BUILD_STRINGS_MAX][ANCHOR_STR_MAX];
    size_t tracking_string_count;
    uint32_t tracking_scan_back;
    uint32_t tracking_scan_window;
    /* The platform check is the callee that reads every one of these appinfo keys, within platform_scan_window bytes
     * of its start; it looks the app up in the same window. */
    char platform_strings[NATIVE_BUILD_STRINGS_MAX][ANCHOR_STR_MAX];
    size_t platform_string_count;
    uint32_t platform_scan_window;
    uint32_t platform_caller_scan_back; /* where a caller sets the platform check's third argument before the call */
    /* The build check is the one function that names every one of these OS values within build_scan_window bytes of
     * its start. Steam's callers that pass it the app the lookup found, within build_caller_scan_back bytes before the
     * call, pass the same constant OS type there. */
    char build_strings[NATIVE_BUILD_STRINGS_MAX][ANCHOR_STR_MAX];
    size_t build_string_count;
    uint32_t build_scan_back;
    uint32_t build_scan_window;
    uint32_t build_caller_scan_back;
    /* The exported functions that return the running OS type and compare two OS types, and the library next to
     * steamclient.dylib that exports them (steamclient.dylib imports them from there). */
    char os_type_symbol[ANCHOR_STR_MAX];
    char os_compat_symbol[ANCHOR_STR_MAX];
    char os_type_library[ANCHOR_STR_MAX];
} NativeBuildCheckAnchor;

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

    uint32_t map_nodes_offset;
    uint32_t map_count_offset;
    uint32_t map_node_stride;
    uint32_t map_node_key_offset;
    uint32_t map_node_val_offset;
    uint32_t mapping_name_offset;

    int32_t specify_priority;
    uint32_t vtable_type_name_slot;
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
    /* The element validator of the tool vector names each field next to its offset. */
    char tool_name_field[ANCHOR_STR_MAX];
    char tool_display_name_field[ANCHOR_STR_MAX];

    uint32_t dispatch_scan_back;
    uint32_t recvpkt_scan_back;
    uint32_t broadcast_scan_back;
    uint32_t specify_scan_back;
    uint32_t async_send_scan_back;
    uint32_t serialize_body_scan_back;
    uint32_t tool_validator_scan_back; /* bytes back from a field name to the validator's first instruction */
    uint32_t tool_stride_scan_window;  /* bytes on each side of the call to the validator, for the loop's stride */

    uint32_t dispatch_helper_window;
    uint32_t dispatch_stack_offset;
    uint32_t reply_msg_type;
    uint32_t reply_alloc_size;
    uint32_t msg_body_vec_offset;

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

/* CClientDRMDownloadJob: the GUID-extraction step macOS Steam leaves as a stub, and the job fields it works on.
 * steamclient_locate_ceg_extract reads the offsets of those fields from the stub, the job and the constructor. */
typedef struct {
    char stub_string[ANCHOR_STR_MAX]; /* the stub's failure log line */
    char job_string[ANCHOR_STR_MAX];  /* the name the job gives the threaded step */
    uint32_t stub_scan_back;
    uint32_t stub_scan_window;
    uint32_t job_scan_window; /* bytes on each side of the job's reference to job_string */
    /* The job constructor gives the job the download flags of a compatibility-tool launch on SteamOS and Linux
     * (compat_flags) or those of a native one (native_flags); they go into the request to Valve. */
    char ctor_string[ANCHOR_STR_MAX];
    uint32_t ctor_scan_window;
    uint32_t native_flags;
    uint32_t compat_flags;
} CegExtractAnchor;

/* steamservice.dylib's service-module manager: AddModule keeps a module Valve's server sends, CallFunction calls a
 * function in it (both confirmed in steamservice_locate_ceg_servicecall). */
typedef struct {
    char add_string[ANCHOR_STR_MAX];  /* AddModule's "invalid module" assert */
    char call_string[ANCHOR_STR_MAX]; /* CallFunction's result assert */
    uint32_t add_scan_back;
    uint32_t call_scan_back;
    uint32_t call_scan_window;
    /* CallFunction's stack arguments, as offsets from its frame pointer: input size, the output buffer it allocates
     * and the output size (capacity in, length out). */
    uint32_t in_size_arg_offset;
    uint32_t out_arg_offset;
    uint32_t out_size_arg_offset;
    uint32_t alloc_slot_offset; /* the vtable slot of Steam's allocator that allocates the output buffer */
    uint32_t result_ok;
    uint32_t result_too_large;
    /* CWorkItemFunctionCall::ThreadProcess (the function after the one returning this name) runs a queued call:
     * through CallFunction, or, when the work item's flags have compat_call_bit, through the compatibility-tool path
     * macOS Steam leaves as a stub. */
    char work_item_string[ANCHOR_STR_MAX];
    uint32_t work_scan_window;
    uint32_t work_flags_offset;
    uint32_t compat_call_bit;
    struct {
        uint32_t result_failed; /* what Steam for Linux returns when steamservice.exe fails */
    } unverified_layout;
} CegServicecallAnchor;

typedef struct {
    int schema_version;
    bool validated;
    char steam_build[64];       /* a label for status lines and the app; the binary is identified by steamclient_uuid */
    MachoUuid steamclient_uuid; /* the arm64 LC_UUID of the steamclient.dylib the file was validated on */
    char arch[32];

    CompatEnableAnchor compat_enable;
    OslistOverrideAnchor oslist_override;
    NativeBuildCheckAnchor native_build_check;
    CompatWebuiAnchor compat_webui;
    TerminateAnchor terminate_fallback;
    CegExtractAnchor ceg_extract;
    CegServicecallAnchor ceg_servicecall;

    /* steamui scripts that must contain every webpatch anchor (by file name). */
    char webpatch_files[WEBPATCH_FILE_MAX][ANCHOR_STR_MAX];
    size_t webpatch_file_count;
    char webpatch_anchors[WEBPATCH_ANCHOR_MAX][ANCHOR_STR_MAX];
    size_t webpatch_anchor_count;
    uint32_t webpatch_gate_scan_back;
    char webpatch_replacement[ANCHOR_STR_MAX];
} AnchorDB;

/* Parses an anchor file into out. Returns true only when every key of the schema is present and every value is in
 * range; otherwise out is zeroed and the first problem, naming its key, is written to err (if non-NULL). */
bool anchor_db_parse_json(const char *json_text, AnchorDB *out, char *err, size_t err_cap);

/* anchor_db_parse_json on the contents of the file at path. */
bool anchor_db_read_file(const char *path, AnchorDB *out, char *err, size_t err_cap);

/* Finds the anchor file of the steamclient.dylib whose arm64 LC_UUID is steamclient_uuid: reads every *.json of
 * anchors_dir in name order, skips the ones that do not parse and keeps the one whose steamclient_uuid matches. Sets
 * out->validated on success. Two matching files are an error and nothing is loaded. On failure out is zeroed
 * (validated is false) and the reason, with the UUID in text form when nothing matched, is written to err (if
 * non-NULL). */
bool anchor_db_find(const char *anchors_dir, const MachoUuid *steamclient_uuid, AnchorDB *out, char *err,
                    size_t err_cap);

#endif
