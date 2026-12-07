#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "core/enabler_log.h"
#include "features/compat_proto.h"

#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    EMPTY_MSG_VTABLE_SLOTS = 16,
    MAX_APP_MAPPINGS = 4096,
    MAX_COMPAT_TOOLS = 128,
    TOOL_NAME_MAX = 128,
    WEBUI_RESP_BUF_SIZE = 8192,
    WEBUI_REQ_STACK_MAX = 512,
    OBJ_PTR_ALIGN_MASK = 7ULL,
    ERESULT_OK = 1,
    ERESULT_FAIL = 2,
    REPLACEMENT_BODY_LEN_PREFIX_BYTES = 4,
};

static const uintptr_t k_min_user_ptr = (uintptr_t)1 << 16;
static const uintptr_t k_max_user_ptr = (uintptr_t)1 << 48;
static const char k_compat_mgr_prefix[] = "CompatManager.";
static const bool k_tool_is_legacy = false;
static const bool k_tool_is_incompatible = false;
static const char *k_feature = "compat_webui";

/* C Dobby hooks carry no user-data parameter, so this single struct bridges the three
 * hook trampolines into WebUI state; internal helpers receive const WebuiState *st explicitly. */
typedef struct {
    SteamclientCtx *ctx;
    void (*orig_dispatch_msg)(void *dispatcher, void *net_pkt);
    void (*orig_recvpkt)(void *transport, void *net_pkt);
    void (*orig_specify_tool)(void *compat_mgr, uint32_t appid, const char *tool_name, const char *config,
                              int priority);
    void (*fn_broadcast_notification)(void *transport, const char *name, void *msg_lite);
    bool (*fn_async_send)(void *protobuf_msg, uint32_t msg_type);
    void (*fn_msg_ctor_pkt)(void *msg, void *net_pkt);
    void (*fn_msg_dtor)(void *msg);
    void (*fn_msg_ctor_reply)(void *msg, int msg_type, void *req_msg);
    const uint8_t *(*fn_msg_body_data)(void *msg);
    size_t (*fn_msg_body_size)(void *msg);
    void (*fn_vec_set_count)(void *utl_vec, int count);
    void *(*fn_op_new)(size_t size);
    void *empty_msg_vtable[EMPTY_MSG_VTABLE_SLOTS];
} WebuiState;

/* Process-lifetime WebUI hook state; ctx is owned by enabler_init.c. */
static WebuiState g_webui;

static uintptr_t empty_msg_stub_zero(void *self) {
    (void)self;
    return 0;
}
static size_t empty_msg_byte_size_long(void *self) {
    (void)self;
    return 0;
}
static uint8_t *empty_msg_internal_serialize(void *self, uint8_t *target, void *stream) {
    (void)self;
    (void)stream;
    return target;
}
static const char *empty_msg_type_name(void *self) {
    (void)self;
    return "CCompatManager_StateChanged_Notification";
}

static void init_empty_msg_vtable(WebuiState *st, const CompatWebuiUnverifiedLayout *ul) {
    for (size_t i = 0; i < EMPTY_MSG_VTABLE_SLOTS; i++) {
        st->empty_msg_vtable[i] = (void *)empty_msg_stub_zero;
    }
    if (ul->vtable_type_name_slot < EMPTY_MSG_VTABLE_SLOTS) {
        st->empty_msg_vtable[ul->vtable_type_name_slot] = (void *)empty_msg_type_name;
    }
    if (ul->vtable_byte_size_slot < EMPTY_MSG_VTABLE_SLOTS) {
        st->empty_msg_vtable[ul->vtable_byte_size_slot] = (void *)empty_msg_byte_size_long;
    }
    if (ul->vtable_serialize_slot < EMPTY_MSG_VTABLE_SLOTS) {
        st->empty_msg_vtable[ul->vtable_serialize_slot] = (void *)empty_msg_internal_serialize;
    }
}

typedef struct {
    void **vtable;
    uint64_t internal_metadata;
} EmptyMessageLite;

static void emit_state_changed_notification(const WebuiState *st) {
    void *transport = st->ctx
        ? atomic_load_explicit(&st->ctx->webui_transport, memory_order_acquire)
        : NULL;
    if (!transport || !st->fn_broadcast_notification) return;
    EmptyMessageLite msg = { .vtable = (void **)st->empty_msg_vtable, .internal_metadata = 0 };
    st->fn_broadcast_notification(transport, "CompatManager.NotifyStateChanged#1", &msg);
    gluon_log_info("compat_webui: emitted CompatManager.NotifyStateChanged#1");
}

static bool is_valid_cstr_ptr(uintptr_t p) {
    return p >= k_min_user_ptr && p < k_max_user_ptr;
}

static bool is_valid_obj_ptr(uintptr_t p) {
    return is_valid_cstr_ptr(p) && (p & OBJ_PTR_ALIGN_MASK) == 0;
}

static const char *read_tagged_cpp_string(uint64_t tagged_ptr, uint32_t sso_flag_offset) {
    uintptr_t p = (uintptr_t)(tagged_ptr & ~1ULL);
    if (!is_valid_cstr_ptr(p)) return "";
    const uint8_t *s = (const uint8_t *)p;
    if ((int8_t)s[sso_flag_offset] < 0) {
        const char *heap_str = *(const char *const *)s;
        return is_valid_cstr_ptr((uintptr_t)heap_str) ? heap_str : "";
    }
    return (const char *)s;
}

static const char *read_cpp_str_field(const void *base, size_t offset) {
    if (!is_valid_obj_ptr((uintptr_t)base)) return "";
    const char *p = *(const char *const *)((const uint8_t *)base + offset);
    return is_valid_cstr_ptr((uintptr_t)p) ? p : "";
}

static void find_app_mapping(void *compat_mgr, uint32_t mappings_map_offset,
                             const CompatWebuiUnverifiedLayout *ul, uint32_t appid,
                             char *out_name, size_t out_size) {
    out_name[0] = '\0';
    if (!is_valid_obj_ptr((uintptr_t)compat_mgr)) return;
    const uint8_t *map = (const uint8_t *)compat_mgr + mappings_map_offset;
    const uint8_t *nodes = *(const uint8_t *const *)(map + ul->map_nodes_offset);
    int32_t node_count = *(const int32_t *)(map + ul->map_count_offset);
    if (!is_valid_obj_ptr((uintptr_t)nodes) || node_count <= 0 || node_count > MAX_APP_MAPPINGS) return;

    for (int32_t i = 0; i < node_count; i++) {
        const uint8_t *node = nodes + (size_t)i * ul->map_node_stride;
        uint32_t key = *(const uint32_t *)(node + ul->map_node_key_offset);
        const void *mapping = *(const void *const *)(node + ul->map_node_val_offset);
        if (key == appid && is_valid_obj_ptr((uintptr_t)mapping)) {
            const char *name = read_cpp_str_field(mapping, ul->mapping_name_offset);
            if (name[0] != '\0') {
                snprintf(out_name, out_size, "%s", name);
                return;
            }
        }
    }
}

static size_t collect_compat_tools(void *cm, uint32_t tools_vec_offset,
                                   const CompatWebuiUnverifiedLayout *ul, const char *default_tool,
                                   const char *selected_tool, CompatToolEntry *entries, size_t max_entries) {
    const uint8_t *vec = (const uint8_t *)cm + tools_vec_offset;
    const uint8_t *elems = *(const uint8_t *const *)(vec + ul->tools_vec_elems_offset);
    int32_t count = *(const int32_t *)(vec + ul->tools_vec_count_offset);
    gluon_log_info("compat_webui: cm=%p vec+%u elems=%p count=%d default='%s' selected='%s'",
                   cm, tools_vec_offset, elems, count, default_tool, selected_tool);
    if (!is_valid_obj_ptr((uintptr_t)elems) || count <= 0 || (size_t)count > max_entries) return 0;

    size_t entry_count = 0;
    const char *active_cmp = selected_tool[0] != '\0' ? selected_tool : default_tool;
    for (int32_t i = 0; i < count; i++) {
        const uint8_t *t = elems + (size_t)i * ul->tool_entry_stride;
        const char *name = read_cpp_str_field(t, ul->tool_name_offset);
        const char *display = read_cpp_str_field(t, ul->tool_display_name_offset);
        if (name[0] == '\0') continue;
        entries[entry_count].name = name;
        entries[entry_count].display_name = display[0] != '\0' ? display : name;
        entries[entry_count].is_default = (default_tool[0] != '\0' && strcmp(name, default_tool) == 0);
        entries[entry_count].is_active = (active_cmp[0] != '\0' && strcmp(name, active_cmp) == 0);
        entries[entry_count].is_legacy = k_tool_is_legacy;
        entries[entry_count].is_incompatible = k_tool_is_incompatible;
        entry_count++;
    }
    return entry_count;
}

static int handle_get_compat_tools(const WebuiState *st, const uint8_t *req_body, size_t req_len,
                                   uint8_t *resp_buf, size_t resp_cap) {
    const CompatWebuiLoc *loc = &st->ctx->compat_webui;
    const CompatWebuiUnverifiedLayout *ul = &st->ctx->db->compat_webui.unverified_layout;
    uint32_t appid = 0;
    (void)compat_proto_decode_get_tools_req(req_body, req_len, &appid);

    void *cm = atomic_load_explicit(&st->ctx->compat_mgr, memory_order_acquire);
    char selected_tool[TOOL_NAME_MAX] = {0};
    char default_tool[TOOL_NAME_MAX] = {0};
    CompatToolEntry entries[MAX_COMPAT_TOOLS];
    size_t entry_count = 0;

    if (cm) {
        find_app_mapping(cm, loc->mappings_map_offset, ul, 0, default_tool, sizeof(default_tool));
        if (appid != 0) {
            find_app_mapping(cm, loc->mappings_map_offset, ul, appid, selected_tool, sizeof(selected_tool));
        } else {
            snprintf(selected_tool, sizeof(selected_tool), "%s", default_tool);
        }
        entry_count = collect_compat_tools(cm, loc->tools_vec_offset, ul, default_tool, selected_tool,
                                           entries, MAX_COMPAT_TOOLS);
    }

    return compat_proto_encode_get_tools_resp(resp_buf, resp_cap, entries, entry_count, selected_tool, default_tool);
}

static int handle_specify_compat_tool(const WebuiState *st, const uint8_t *req_body, size_t req_len) {
    const CompatWebuiUnverifiedLayout *ul = &st->ctx->db->compat_webui.unverified_layout;
    uint32_t appid = 0;
    char tool_name[TOOL_NAME_MAX];
    if (!compat_proto_decode_specify_req(req_body, req_len, &appid, tool_name, sizeof(tool_name))) {
        return -1;
    }
    void *cm = atomic_load_explicit(&st->ctx->compat_mgr, memory_order_acquire);
    if (!cm || !st->orig_specify_tool) return -1;
    st->orig_specify_tool(cm, appid, tool_name, "", ul->specify_priority);
    emit_state_changed_notification(st);
    gluon_log_info("compat_webui: SpecifyCompatTool appid=%u tool=%s", appid, tool_name);
    return 0;
}

static void send_webui_response(const WebuiState *st, void *req_msg, const uint8_t *resp_bytes,
                                int resp_len, int eresult) {
    const CompatWebuiLoc *loc = &st->ctx->compat_webui;
    const CompatWebuiUnverifiedLayout *ul = &st->ctx->db->compat_webui.unverified_layout;
    void *resp = st->fn_op_new(loc->reply_alloc_size);
    if (!resp) return;
    st->fn_msg_ctor_reply(resp, (int)loc->reply_msg_type, req_msg);

    uint8_t *hdr = *(uint8_t **)((uint8_t *)resp + ul->msg_header_offset);
    if (hdr) {
        *(uint32_t *)(hdr + ul->hdr_eresult_offset) = (uint32_t)eresult;
        *(uint32_t *)(hdr + ul->hdr_flags_offset) |= ul->hdr_flags_mask;
    }
    if (resp_len > 0 && resp_bytes) {
        /* m_ReplacementBody.SetCount(n) allocates n + 4 bytes and writes n as int32 prefix at body[0..3]. */
        st->fn_vec_set_count((uint8_t *)resp + loc->msg_body_vec_offset, resp_len);
        uint8_t *body = *(uint8_t **)((uint8_t *)resp + loc->msg_body_vec_offset);
        if (body && *(int32_t *)body == (int32_t)resp_len) {
            memcpy(body + REPLACEMENT_BODY_LEN_PREFIX_BYTES, resp_bytes, (size_t)resp_len);
        } else if (body) {
            gluon_log_error("compat_webui: unexpected m_ReplacementBody prefix %d != %d",
                            *(int32_t *)body, resp_len);
        }
    }

    uint32_t msg_type = *(uint32_t *)((uint8_t *)resp + ul->msg_type_offset);
    bool sent = st->fn_async_send(resp, msg_type);
    gluon_log_info("compat_webui: send_webui_response len=%d eresult=%d sent=%d", resp_len, eresult, (int)sent);

    void **vt = *(void ***)resp;
    if (vt && vt[ul->vtable_dtor_slot]) {
        ((void (*)(void *))vt[ul->vtable_dtor_slot])(resp);
    }
}

static bool dispatch_compat_target(const WebuiState *st, uint8_t *req_msg, const char *target) {
    if (strncmp(target, k_compat_mgr_prefix, sizeof(k_compat_mgr_prefix) - 1) == 0) {
        gluon_log_info("compat_webui: received %s", target);
    }
    if (strcmp(target, "CompatManager.GetCompatTools#1") == 0) {
        const uint8_t *body = st->fn_msg_body_data(req_msg);
        size_t body_len = st->fn_msg_body_size(req_msg);
        uint8_t resp_buf[WEBUI_RESP_BUF_SIZE];
        int rlen = handle_get_compat_tools(st, body, body_len, resp_buf, sizeof(resp_buf));
        gluon_log_info("compat_webui: GetCompatTools#1 body_len=%zu resp_len=%d", body_len, rlen);
        send_webui_response(st, req_msg, rlen >= 0 ? resp_buf : NULL, rlen >= 0 ? rlen : 0,
                            rlen >= 0 ? ERESULT_OK : ERESULT_FAIL);
        return true;
    }
    if (strcmp(target, "CompatManager.SpecifyCompatTool#1") == 0) {
        const uint8_t *body = st->fn_msg_body_data(req_msg);
        size_t body_len = st->fn_msg_body_size(req_msg);
        int rc = handle_specify_compat_tool(st, body, body_len);
        send_webui_response(st, req_msg, NULL, 0, rc == 0 ? ERESULT_OK : ERESULT_FAIL);
        return true;
    }
    return false;
}

static void hook_dispatch_msg(void *dispatcher, void *net_pkt) {
    const CompatWebuiUnverifiedLayout *ul = &g_webui.ctx->db->compat_webui.unverified_layout;
    uint8_t req_msg[WEBUI_REQ_STACK_MAX];
    size_t msg_size = ul->req_msg_stack_size <= sizeof(req_msg) ? ul->req_msg_stack_size : sizeof(req_msg);
    memset(req_msg, 0, msg_size);
    g_webui.fn_msg_ctor_pkt(req_msg, net_pkt);

    bool handled = false;
    if ((req_msg[ul->req_invalid_offset] & 1) == 0) {
        const uint8_t *hdr = *(const uint8_t *const *)(req_msg + ul->msg_header_offset);
        if (hdr) {
            uint64_t tagged_name = *(const uint64_t *)(hdr + ul->hdr_target_name_offset);
            const char *target = read_tagged_cpp_string(tagged_name, ul->cpp_string_sso_flag_offset);
            handled = dispatch_compat_target(&g_webui, req_msg, target);
        }
    }

    g_webui.fn_msg_dtor(req_msg);
    if (!handled && g_webui.orig_dispatch_msg) {
        g_webui.orig_dispatch_msg(dispatcher, net_pkt);
    }
}

static void hook_recvpkt(void *transport, void *net_pkt) {
    if (g_webui.ctx) {
        atomic_store_explicit(&g_webui.ctx->webui_transport, transport, memory_order_release);
    }
    if (g_webui.orig_recvpkt) g_webui.orig_recvpkt(transport, net_pkt);
}

static void hook_specify_tool(void *compat_mgr, uint32_t appid, const char *tool_name, const char *config,
                              int priority) {
    if (!g_webui.orig_specify_tool) return;
    g_webui.orig_specify_tool(compat_mgr, appid, tool_name, config, priority);
    emit_state_changed_notification(&g_webui);
}

static void bind_webui_helpers(WebuiState *st, const MachoImage *sc, const CompatWebuiLoc *loc) {
    st->fn_msg_ctor_pkt = (void (*)(void *, void *))macho_image_ptr(sc, loc->msg_ctor_pkt_vm);
    st->fn_msg_body_data = (const uint8_t *(*)(void *))macho_image_ptr(sc, loc->msg_body_data_vm);
    st->fn_msg_body_size = (size_t (*)(void *))macho_image_ptr(sc, loc->msg_body_size_vm);
    st->fn_msg_dtor = (void (*)(void *))macho_image_ptr(sc, loc->msg_dtor_vm);
    st->fn_msg_ctor_reply = (void (*)(void *, int, void *))macho_image_ptr(sc, loc->msg_ctor_reply_vm);
    st->fn_op_new = (void *(*)(size_t))macho_image_ptr(sc, loc->op_new_vm);
    st->fn_vec_set_count = (void (*)(void *, int))macho_image_ptr(sc, loc->vec_set_count_vm);
    st->fn_broadcast_notification = (void (*)(void *, const char *, void *))macho_image_ptr(sc, loc->broadcast_vm);
    st->fn_async_send = (bool (*)(void *, uint32_t))macho_image_ptr(sc, loc->async_send_vm);
}

bool feat_compat_webui_init(const EnablerConfig *cfg, SteamclientCtx *ctx) {
    if (enabler_feature_check_disabled(cfg, k_feature)) return false;

    bool dep_skip = false;
    char dep_detail[96];
    if (!enabler_dependency_status(ctx->compat_enable_state, "compat_enable", &dep_skip,
                                   dep_detail, sizeof(dep_detail))) {
        return dep_skip
            ? enabler_feature_skip(cfg, k_feature, dep_detail)
            : enabler_feature_fail(cfg, k_feature, dep_detail, dep_detail);
    }

    const CompatWebuiLoc *loc = &ctx->compat_webui;
    if (!loc->ok) {
        return enabler_feature_fail(cfg, k_feature, loc->fail_reason ? loc->fail_reason : "anchor not found",
                                    loc->fail_reason ? loc->fail_reason : "failed to resolve WebUI anchors");
    }

    g_webui.ctx = ctx;
    init_empty_msg_vtable(&g_webui, &ctx->db->compat_webui.unverified_layout);
    bind_webui_helpers(&g_webui, &ctx->sc, loc);

    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, loc->dispatch_vm), (void *)hook_dispatch_msg,
         (void **)&g_webui.orig_dispatch_msg, "BDispatchMessage"},
        {macho_image_ptr(&ctx->sc, loc->recvpkt_vm), (void *)hook_recvpkt,
         (void **)&g_webui.orig_recvpkt, "RecvPkt"},
        {macho_image_ptr(&ctx->sc, loc->specify_vm), (void *)hook_specify_tool,
         (void **)&g_webui.orig_specify_tool, "InternalSpecifyCompatTool"},
    };
    if (!enabler_feature_install_hooks(cfg, k_feature, specs, 3)) {
        return false;
    }

    char detail[128];
    snprintf(detail, sizeof(detail), "dispatch=0x%llx specify=0x%llx (vec+%u map+%u)",
             (unsigned long long)loc->dispatch_vm, (unsigned long long)loc->specify_vm,
             loc->tools_vec_offset, loc->mappings_map_offset);
    return enabler_feature_ok(cfg, k_feature, detail);
}
