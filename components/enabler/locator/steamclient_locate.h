#ifndef GLUON_STEAMCLIENT_LOCATE_H
#define GLUON_STEAMCLIENT_LOCATE_H

#include "locator/anchor_db.h"
#include "locator/macho_scan.h"

#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
    FEAT_STATE_PENDING = 0,
    FEAT_STATE_OK,
    FEAT_STATE_FAILED,
    FEAT_STATE_DISABLED,
} EnablerFeatureState;

typedef struct {
    bool ok;
    const char *fail_reason;
    uint64_t func_vm;
    uint32_t flag_offset;
    uint64_t ctor_cset_vm;
    uint8_t ctor_cset_reg;
} CompatEnableLoc;

typedef struct {
    bool ok;
    const char *fail_reason;
    uint64_t func_vm;
} OslistOverrideLoc;

typedef struct {
    bool ok;
    const char *fail_reason;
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
    uint32_t tools_vec_offset;
    uint32_t mappings_map_offset;
    uint32_t msg_body_vec_offset;
    uint32_t reply_msg_type;
    uint32_t reply_alloc_size;
} CompatWebuiLoc;

typedef struct {
    bool ok;
    const char *fail_reason;
    uint64_t func_vm;
} TerminateLoc;

typedef struct {
    MachoImage sc;
    const AnchorDB *db;
    CompatEnableLoc compat_enable;
    OslistOverrideLoc oslist_override;
    CompatWebuiLoc compat_webui;
    TerminateLoc terminate;
    EnablerFeatureState compat_enable_state;
    _Atomic(void *) compat_mgr;
    _Atomic(void *) webui_transport;
} SteamclientCtx;

/* Evaluates whether a dependent feature can initialize given dep_state. Returns true if satisfied;
 * otherwise returns false, sets *out_should_skip (true when disabled, false when failed), and
 * writes a human-readable detail message. */
bool enabler_dependency_status(EnablerFeatureState dep_state, const char *dep_name,
                               bool *out_should_skip, char *detail, size_t detail_cap);

/* Pure buffer-testable locators (require no dyld calls). */
bool steamclient_locate_compat_enable(const MachoImage *sc, const CompatEnableAnchor *anchor, CompatEnableLoc *out);
bool steamclient_locate_oslist_override(const MachoImage *sc, const OslistOverrideAnchor *anchor,
                                        uint64_t compat_enable_vm, OslistOverrideLoc *out);
bool steamclient_locate_compat_webui(const MachoImage *sc, const CompatWebuiAnchor *anchor, CompatWebuiLoc *out);
bool steamclient_locate_terminate(const MachoImage *sc, const TerminateAnchor *anchor, TerminateLoc *out);

/* Resolves all steamclient.dylib locations once into ctx. */
void steamclient_locate_all(const MachoImage *sc, const AnchorDB *db, SteamclientCtx *ctx);

#endif
