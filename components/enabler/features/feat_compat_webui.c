#include "features/enabler_features.h"

#include "core/enabler_feature.h"
#include "core/enabler_hooks.h"
#include "core/enabler_log.h"
#include "features/compat_proto.h"

#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *k_feature = "compat_webui";

static SteamclientCtx *g_ctx = NULL;
static void (*orig_dispatch_msg)(void *dispatcher, void *net_pkt) = NULL;
static void (*orig_recvpkt)(void *transport, void *net_pkt) = NULL;
static void (*orig_specify_tool)(void *compat_mgr, uint32_t appid, const char *tool_name, const char *config,
                                 int priority) = NULL;
static void (*fn_broadcast_notification)(void *transport, const char *name, void *msg_lite) = NULL;
static bool (*fn_async_send)(void *protobuf_msg, uint32_t msg_type) = NULL;
static void (*fn_msg_ctor_pkt)(void *msg, void *net_pkt) = NULL;
static void (*fn_msg_dtor)(void *msg) = NULL;
static void (*fn_msg_ctor_reply)(void *msg, int msg_type, void *req_msg) = NULL;
static const uint8_t *(*fn_msg_body_data)(void *msg) = NULL;
static size_t (*fn_msg_body_size)(void *msg) = NULL;
static void (*fn_vec_set_count)(void *utl_vec, int count) = NULL;
static void *(*fn_op_new)(size_t size) = NULL;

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

static void *g_empty_msg_vtable[16];

static void init_empty_msg_vtable(const CompatWebuiAnchor *w) {
    for (size_t i = 0; i < 16; i++) g_empty_msg_vtable[i] = (void *)empty_msg_stub_zero;
    if (w->vtable_type_name_slot < 16) g_empty_msg_vtable[w->vtable_type_name_slot] = (void *)empty_msg_type_name;
    if (w->vtable_byte_size_slot < 16) g_empty_msg_vtable[w->vtable_byte_size_slot] = (void *)empty_msg_byte_size_long;
    if (w->vtable_serialize_slot < 16) g_empty_msg_vtable[w->vtable_serialize_slot] = (void *)empty_msg_internal_serialize;
}

typedef struct {
    void **vtable;
    uint64_t internal_metadata;
} EmptyMessageLite;

static void emit_state_changed_notification(void) {
    void *transport = g_ctx ? atomic_load_explicit(&g_ctx->webui_transport, memory_order_acquire) : NULL;
    if (!transport || !fn_broadcast_notification) return;
    EmptyMessageLite msg = { .vtable = g_empty_msg_vtable, .internal_metadata = 0 };
    fn_broadcast_notification(transport, "CompatManager.NotifyStateChanged#1", &msg);
    gluon_log_info("compat_webui: emitted CompatManager.NotifyStateChanged#1");
}

static bool is_valid_cstr_ptr(uintptr_t p) {
    return p >= ((uintptr_t)1 << 16) && p < ((uintptr_t)1 << 48);
}

static bool is_valid_obj_ptr(uintptr_t p) {
    return is_valid_cstr_ptr(p) && (p & 7ULL) == 0;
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

static void find_app_mapping(void *compat_mgr, const CompatWebuiAnchor *w, uint32_t appid,
                             char *out_name, size_t out_size) {
    out_name[0] = '\0';
    if (!is_valid_obj_ptr((uintptr_t)compat_mgr)) return;
    const uint8_t *map = (const uint8_t *)compat_mgr + w->mappings_map_offset;
    const uint8_t *nodes = *(const uint8_t *const *)(map + w->map_nodes_offset);
    int32_t node_count = *(const int32_t *)(map + w->map_count_offset);
    if (!is_valid_obj_ptr((uintptr_t)nodes) || node_count <= 0 || node_count > 4096) return;

    for (int32_t i = 0; i < node_count; i++) {
        const uint8_t *node = nodes + (size_t)i * w->map_node_stride;
        uint32_t key = *(const uint32_t *)(node + w->map_node_key_offset);
        const void *mapping = *(const void *const *)(node + w->map_node_val_offset);
        if (key == appid && is_valid_obj_ptr((uintptr_t)mapping)) {
            const char *name = read_cpp_str_field(mapping, w->mapping_name_offset);
            if (name[0] != '\0') {
                snprintf(out_name, out_size, "%s", name);
                return;
            }
        }
    }
}

static size_t collect_compat_tools(void *cm, const CompatWebuiAnchor *w, const char *default_tool,
                                   const char *selected_tool, CompatToolEntry *entries, size_t max_entries) {
    const uint8_t *vec = (const uint8_t *)cm + w->tools_vec_offset;
    const uint8_t *elems = *(const uint8_t *const *)(vec + w->tools_vec_elems_offset);
    int32_t count = *(const int32_t *)(vec + w->tools_vec_count_offset);
    gluon_log_info("compat_webui: cm=%p vec+%u elems=%p count=%d default='%s' selected='%s'",
                   cm, w->tools_vec_offset, elems, count, default_tool, selected_tool);
    if (!is_valid_obj_ptr((uintptr_t)elems) || count <= 0 || (size_t)count > max_entries) return 0;

    size_t entry_count = 0;
    const char *active_cmp = selected_tool[0] != '\0' ? selected_tool : default_tool;
    for (int32_t i = 0; i < count; i++) {
        const uint8_t *t = elems + (size_t)i * w->tool_entry_stride;
        const char *name = read_cpp_str_field(t, w->tool_name_offset);
        const char *display = read_cpp_str_field(t, w->tool_display_name_offset);
        if (name[0] == '\0') continue;
        entries[entry_count].name = name;
        entries[entry_count].display_name = display[0] != '\0' ? display : name;
        entries[entry_count].is_default = (default_tool[0] != '\0' && strcmp(name, default_tool) == 0);
        entries[entry_count].is_active = (active_cmp[0] != '\0' && strcmp(name, active_cmp) == 0);
        entries[entry_count].is_legacy = false;
        entries[entry_count].is_incompatible = false;
        entry_count++;
    }
    return entry_count;
}

static int handle_get_compat_tools(const uint8_t *req_body, size_t req_len, uint8_t *resp_buf, size_t resp_cap) {
    const CompatWebuiAnchor *w = &g_ctx->db->compat_webui;
    uint32_t appid = 0;
    (void)compat_proto_decode_get_tools_req(req_body, req_len, &appid);

    void *cm = atomic_load_explicit(&g_ctx->compat_mgr, memory_order_acquire);
    char selected_tool[128] = {0};
    char default_tool[128] = {0};
    CompatToolEntry entries[128];
    size_t entry_count = 0;

    if (cm) {
        find_app_mapping(cm, w, 0, default_tool, sizeof(default_tool));
        if (appid != 0) {
            find_app_mapping(cm, w, appid, selected_tool, sizeof(selected_tool));
        } else {
            snprintf(selected_tool, sizeof(selected_tool), "%s", default_tool);
        }
        entry_count = collect_compat_tools(cm, w, default_tool, selected_tool, entries, 128);
    }

    return compat_proto_encode_get_tools_resp(resp_buf, resp_cap, entries, entry_count, selected_tool, default_tool);
}

static int handle_specify_compat_tool(const uint8_t *req_body, size_t req_len) {
    const CompatWebuiAnchor *w = &g_ctx->db->compat_webui;
    uint32_t appid = 0;
    char tool_name[128];
    if (!compat_proto_decode_specify_req(req_body, req_len, &appid, tool_name, sizeof(tool_name))) {
        return -1;
    }
    void *cm = atomic_load_explicit(&g_ctx->compat_mgr, memory_order_acquire);
    if (!cm || !orig_specify_tool) return -1;
    orig_specify_tool(cm, appid, tool_name, "", w->specify_priority);
    emit_state_changed_notification();
    gluon_log_info("compat_webui: SpecifyCompatTool appid=%u tool=%s", appid, tool_name);
    return 0;
}

static void send_webui_response(void *req_msg, const uint8_t *resp_bytes, int resp_len, int eresult) {
    const CompatWebuiAnchor *w = &g_ctx->db->compat_webui;
    void *resp = fn_op_new(w->reply_alloc_size);
    if (!resp) return;
    fn_msg_ctor_reply(resp, (int)w->reply_msg_type, req_msg);

    uint8_t *hdr = *(uint8_t **)((uint8_t *)resp + w->msg_header_offset);
    if (hdr) {
        *(uint32_t *)(hdr + w->hdr_eresult_offset) = (uint32_t)eresult;
        *(uint32_t *)(hdr + w->hdr_flags_offset) |= w->hdr_flags_mask;
    }
    if (resp_len > 0 && resp_bytes) {
        /* m_ReplacementBody.SetCount(n) allocates n + 4 bytes and writes n as int32 prefix at body[0..3]. */
        fn_vec_set_count((uint8_t *)resp + w->msg_body_vec_offset, resp_len);
        uint8_t *body = *(uint8_t **)((uint8_t *)resp + w->msg_body_vec_offset);
        if (body && *(int32_t *)body == (int32_t)resp_len) {
            memcpy(body + 4, resp_bytes, (size_t)resp_len);
        } else if (body) {
            gluon_log_error("compat_webui: unexpected m_ReplacementBody prefix %d != %d",
                            *(int32_t *)body, resp_len);
        }
    }

    uint32_t msg_type = *(uint32_t *)((uint8_t *)resp + w->msg_type_offset);
    bool sent = fn_async_send(resp, msg_type);
    gluon_log_info("compat_webui: send_webui_response len=%d eresult=%d sent=%d", resp_len, eresult, (int)sent);

    void **vt = *(void ***)resp;
    if (vt && vt[w->vtable_dtor_slot]) {
        ((void (*)(void *))vt[w->vtable_dtor_slot])(resp);
    }
}

static bool dispatch_compat_target(uint8_t *req_msg, const char *target) {
    if (strncmp(target, "CompatManager.", 14) == 0) {
        gluon_log_info("compat_webui: received %s", target);
    }
    if (strcmp(target, "CompatManager.GetCompatTools#1") == 0) {
        const uint8_t *body = fn_msg_body_data(req_msg);
        size_t body_len = fn_msg_body_size(req_msg);
        uint8_t resp_buf[8192];
        int rlen = handle_get_compat_tools(body, body_len, resp_buf, sizeof(resp_buf));
        gluon_log_info("compat_webui: GetCompatTools#1 body_len=%zu resp_len=%d", body_len, rlen);
        send_webui_response(req_msg, rlen >= 0 ? resp_buf : NULL, rlen >= 0 ? rlen : 0, rlen >= 0 ? 1 : 2);
        return true;
    }
    if (strcmp(target, "CompatManager.SpecifyCompatTool#1") == 0) {
        const uint8_t *body = fn_msg_body_data(req_msg);
        size_t body_len = fn_msg_body_size(req_msg);
        int rc = handle_specify_compat_tool(body, body_len);
        send_webui_response(req_msg, NULL, 0, rc == 0 ? 1 : 2);
        return true;
    }
    return false;
}

static void hook_dispatch_msg(void *dispatcher, void *net_pkt) {
    const CompatWebuiAnchor *w = &g_ctx->db->compat_webui;
    uint8_t req_msg[512];
    size_t msg_size = w->req_msg_stack_size <= sizeof(req_msg) ? w->req_msg_stack_size : sizeof(req_msg);
    memset(req_msg, 0, msg_size);
    fn_msg_ctor_pkt(req_msg, net_pkt);

    bool handled = false;
    if ((req_msg[w->req_invalid_offset] & 1) == 0) {
        const uint8_t *hdr = *(const uint8_t *const *)(req_msg + w->msg_header_offset);
        if (hdr) {
            uint64_t tagged_name = *(const uint64_t *)(hdr + w->hdr_target_name_offset);
            const char *target = read_tagged_cpp_string(tagged_name, w->cpp_string_sso_flag_offset);
            handled = dispatch_compat_target(req_msg, target);
        }
    }

    fn_msg_dtor(req_msg);
    if (!handled && orig_dispatch_msg) {
        orig_dispatch_msg(dispatcher, net_pkt);
    }
}

static void hook_recvpkt(void *transport, void *net_pkt) {
    if (g_ctx) {
        atomic_store_explicit(&g_ctx->webui_transport, transport, memory_order_release);
    }
    if (orig_recvpkt) orig_recvpkt(transport, net_pkt);
}

static void hook_specify_tool(void *compat_mgr, uint32_t appid, const char *tool_name, const char *config,
                              int priority) {
    if (!orig_specify_tool) return;
    orig_specify_tool(compat_mgr, appid, tool_name, config, priority);
    emit_state_changed_notification();
}

static void bind_webui_helpers(const MachoImage *sc, const CompatWebuiLoc *loc) {
    fn_msg_ctor_pkt = (void (*)(void *, void *))macho_image_ptr(sc, loc->msg_ctor_pkt_vm);
    fn_msg_body_data = (const uint8_t *(*)(void *))macho_image_ptr(sc, loc->msg_body_data_vm);
    fn_msg_body_size = (size_t (*)(void *))macho_image_ptr(sc, loc->msg_body_size_vm);
    fn_msg_dtor = (void (*)(void *))macho_image_ptr(sc, loc->msg_dtor_vm);
    fn_msg_ctor_reply = (void (*)(void *, int, void *))macho_image_ptr(sc, loc->msg_ctor_reply_vm);
    fn_op_new = (void *(*)(size_t))macho_image_ptr(sc, loc->op_new_vm);
    fn_vec_set_count = (void (*)(void *, int))macho_image_ptr(sc, loc->vec_set_count_vm);
    fn_broadcast_notification = (void (*)(void *, const char *, void *))macho_image_ptr(sc, loc->broadcast_vm);
    fn_async_send = (bool (*)(void *, uint32_t))macho_image_ptr(sc, loc->async_send_vm);
}

bool feat_compat_webui_init(const EnablerConfig *cfg, SteamclientCtx *ctx) {
    if (enabler_feature_check_disabled(cfg, k_feature)) return false;

    const CompatWebuiLoc *loc = &ctx->compat_webui;
    if (!loc->ok) {
        return enabler_feature_fail(cfg, k_feature, loc->fail_reason ? loc->fail_reason : "anchor not found",
                                    loc->fail_reason ? loc->fail_reason : "failed to resolve WebUI anchors");
    }

    g_ctx = ctx;
    init_empty_msg_vtable(&ctx->db->compat_webui);
    bind_webui_helpers(&ctx->sc, loc);

    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, loc->dispatch_vm), (void *)hook_dispatch_msg,
         (void **)&orig_dispatch_msg, "BDispatchMessage"},
        {macho_image_ptr(&ctx->sc, loc->recvpkt_vm), (void *)hook_recvpkt,
         (void **)&orig_recvpkt, "RecvPkt"},
        {macho_image_ptr(&ctx->sc, loc->specify_vm), (void *)hook_specify_tool,
         (void **)&orig_specify_tool, "InternalSpecifyCompatTool"},
    };
    const char *failed_name = NULL;
    if (!enabler_hooks_install_all(specs, 3, &failed_name)) {
        return enabler_feature_fail(cfg, k_feature, "DobbyHook failed", "DobbyHook failed");
    }

    char detail[128];
    snprintf(detail, sizeof(detail), "dispatch=0x%llx specify=0x%llx (vec+%u map+%u)",
             (unsigned long long)loc->dispatch_vm, (unsigned long long)loc->specify_vm,
             loc->tools_vec_offset, loc->mappings_map_offset);
    return enabler_feature_ok(cfg, k_feature, detail);
}
