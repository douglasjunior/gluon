#ifndef GLUON_STEAMCLIENT_LOCATE_H
#define GLUON_STEAMCLIENT_LOCATE_H

#include "locator/anchor_db.h"
#include "locator/macho_scan.h"

#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    const char *failure; /* why it was not located; NULL when it was */
    uint64_t func_vm;
    uint32_t flag_offset; /* of the enabled flag in the compatibility manager, read from the function's load */
    uint64_t ctor_cset_vm;
    uint8_t ctor_cset_reg;
} CompatEnableLoc;

typedef struct {
    const char *failure; /* why it was not located; NULL when it was */
    uint64_t func_vm;
} OslistOverrideLoc;

typedef struct {
    const char *failure; /* why it was not located; NULL when it was */
    uint64_t dispatch_vm;
    uint64_t recvpkt_vm;
    uint64_t broadcast_vm;
    uint64_t specify_vm;
    uint64_t async_send_vm;
    uint64_t msg_ctor_pkt_vm;
    uint64_t msg_body_data_vm;
    uint64_t msg_body_size_vm;
    uint64_t msg_dtor_vm;
    uint64_t msg_ctor_reply_vm;
    uint64_t op_new_vm;
    uint64_t vec_set_count_vm;
    /* Read from the code that names each field (steamclient_locate_compat_webui). */
    uint32_t tools_vec_offset;    /* m_vecCompatTools in the compatibility manager */
    uint32_t mappings_map_offset; /* m_mapAppMappings in the compatibility manager */
    uint32_t tool_entry_stride;   /* size of one tool entry of the vector */
    uint32_t tool_name_offset;
    uint32_t tool_display_name_offset;
    /* In a message object: the flag whose bit 0 marks a request that did not parse, and the pointer to its header. */
    uint32_t req_invalid_offset;
    uint32_t msg_header_offset;
    uint32_t hdr_target_name_offset;     /* the tagged std::string* the handler is looked up by, in the header */
    uint32_t cpp_string_sso_flag_offset; /* the byte of a std::string whose sign says the text is on the heap */
    /* In m_vecCompatTools and m_mapAppMappings, read from their validators. */
    uint32_t tools_vec_elems_offset;
    uint32_t tools_vec_count_offset;
    uint32_t map_nodes_offset;
    uint32_t map_count_offset;
    uint32_t map_node_stride;
    uint32_t map_node_val_offset;
} CompatWebuiLoc;

typedef struct {
    const char *failure; /* why it was not located; NULL when it was */
    uint64_t func_vm;
} TerminateLoc;

typedef struct {
    const char *failure; /* why it was not located; NULL when it was */
    uint64_t stub_vm;    /* CClientDRMDownloadJob's GUID-extraction step */
    /* Offsets in the job object, read from the stub, the job and its constructor. */
    uint32_t path_offset;  /* const char *, the executable */
    uint32_t appid_offset; /* uint32_t */
    uint32_t guid_drm_offset;
    uint32_t guid_split_offset;
    uint32_t guid_merge_offset;
    uint32_t flags_offset; /* the download flags */
} CegExtractLoc;

/* native_build_check: Steam's check of whether an app runs natively on this platform (hooked), the app lookup it starts
 * with, and Steam's check of whether an app's build supports an OS type (called). */
typedef struct {
    const char *failure; /* why it was not located; NULL when it was */
    uint64_t platform_check_vm;
    uint64_t build_check_vm;
    /* Steam's guard before its build check call: os_compat_vm(os_type_vm(), build_os_type) must hold, and the call
     * passes build_os_type too. */
    uint64_t os_type_vm;
    uint64_t os_compat_vm;
    int32_t build_os_type;
    /* The app lookup, read from the platform check's first instructions: the app list is at app_list_offset in the
     * object the pointer at app_cache_slot_vm points to; Steam calls app_cache_wait_vm on the list, then
     * app_list_find_vm with the list and the app id, which returns the app's info or NULL. */
    uint64_t app_cache_slot_vm;
    uint32_t app_list_offset;
    uint64_t app_cache_wait_vm;
    uint64_t app_list_find_vm;
} NativeBuildCheckLoc;

typedef struct {
    MachoImage sc;
    const AnchorDB *db;
    CompatEnableLoc compat_enable;
    OslistOverrideLoc oslist_override;
    CompatWebuiLoc compat_webui;
    TerminateLoc terminate;
    CegExtractLoc ceg_extract;
    NativeBuildCheckLoc native_build_check;
    _Atomic(void *) compat_mgr;
    _Atomic(void *) webui_transport;
} SteamclientCtx;

/* Each locator finds what one feature needs in the image (no dyld calls, so tests run them on synthetic images). It
 * fills out and returns NULL, or returns why it failed. */
const char *steamclient_locate_compat_enable(const MachoImage *sc, const CompatEnableAnchor *anchor,
                                             CompatEnableLoc *out);
const char *steamclient_locate_oslist_override(const MachoImage *sc, const OslistOverrideAnchor *anchor,
                                               uint64_t compat_enable_vm, OslistOverrideLoc *out);
const char *steamclient_locate_compat_webui(const MachoImage *sc, const CompatWebuiAnchor *anchor, CompatWebuiLoc *out);
const char *steamclient_locate_terminate(const MachoImage *sc, const TerminateAnchor *anchor, TerminateLoc *out);
const char *steamclient_locate_ceg_extract(const MachoImage *sc, const CegExtractAnchor *anchor, CegExtractLoc *out);
const char *steamclient_locate_native_build_check(const MachoImage *sc, const NativeBuildCheckAnchor *anchor,
                                                  NativeBuildCheckLoc *out);

/* Runs every locator once and stores the results, with each failure reason, in ctx. */
void steamclient_locate_all(const MachoImage *sc, const AnchorDB *db, SteamclientCtx *ctx);

#endif
