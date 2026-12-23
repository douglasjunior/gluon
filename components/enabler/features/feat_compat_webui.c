#include "features/steamclient_features.h"

#include "core/enabler_hooks.h"
#include "core/enabler_log.h"
#include "features/compat_proto.h"
#include "features/compat_webui_layout.h"

#include <stdatomic.h>
#include <stdio.h>
#include <string.h>

/* Serves the CompatManager WebUI routes the Steam UI calls (see the spec) from Steam's own compatibility manager. */

enum {
    MAX_COMPAT_TOOLS = 128,
    TOOL_NAME_MAX = 128,
    RESPONSE_MAX_BYTES = 8192,
    ERESULT_OK = 1,
    ERESULT_FAIL = 2,
    /* Steam's reply body vector stores the payload length as an int32 before the payload. */
    REPLY_BODY_LENGTH_PREFIX = 4,
};

/* Hook state (see enabler_hooks.h): the originals of the three hooks and the Steam functions they call. */
static struct {
    SteamclientCtx *ctx;
    void (*orig_dispatch_msg)(void *dispatcher, void *net_pkt);
    void (*orig_recvpkt)(void *transport, void *net_pkt);
    void (*orig_specify_tool)(void *compat_mgr, uint32_t appid, const char *tool, const char *config, int priority);
    void (*broadcast_notification)(void *transport, const char *name, void *message);
    bool (*async_send)(void *message, uint32_t msg_type);
    void (*message_from_packet)(void *message, void *net_pkt);
    void (*message_destroy)(void *message);
    void (*reply_construct)(void *reply, int msg_type, void *request);
    const uint8_t *(*body_data)(void *message);
    size_t (*body_size)(void *message);
    void (*vector_set_count)(void *vector, int count);
    void *(*operator_new)(size_t size);
    void *empty_message_vtable[ANCHOR_EMPTY_MSG_VTABLE_SLOTS];
} g_compat_webui;

static const CompatWebuiAnchor *anchor(void) {
    return &g_compat_webui.ctx->db->compat_webui;
}

static const CompatWebuiLoc *loc(void) {
    return &g_compat_webui.ctx->compat_webui;
}

static const CompatWebuiUnverifiedLayout *layout(void) {
    return &g_compat_webui.ctx->db->compat_webui.unverified_layout;
}

/* NotifyStateChanged carries an empty protobuf message. Steam calls its type name and serializer; every other method
 * returns 0, which for ByteSize is also the right answer. */
static uintptr_t empty_message_zero(void *self) {
    (void)self;
    return 0;
}
static uint8_t *empty_message_serialize(void *self, uint8_t *target, void *stream) {
    (void)self;
    (void)stream;
    return target;
}
static const char *empty_message_type_name(void *self) {
    (void)self;
    return "CCompatManager_StateChanged_Notification";
}

static void build_empty_message_vtable(void) {
    for (size_t i = 0; i < ANCHOR_EMPTY_MSG_VTABLE_SLOTS; i++) {
        g_compat_webui.empty_message_vtable[i] = (void *)empty_message_zero;
    }
    g_compat_webui.empty_message_vtable[layout()->vtable_type_name_slot] = (void *)empty_message_type_name;
    g_compat_webui.empty_message_vtable[layout()->vtable_serialize_slot] = (void *)empty_message_serialize;
}

static void notify_state_changed(void) {
    void *transport = atomic_load_explicit(&g_compat_webui.ctx->webui_transport, memory_order_acquire);
    if (!transport) return;
    struct {
        void **vtable;
        uint64_t internal_metadata;
    } message = {g_compat_webui.empty_message_vtable, 0};
    g_compat_webui.broadcast_notification(transport, "CompatManager.NotifyStateChanged#1", &message);
}

static int get_compat_tools(const uint8_t *request, size_t request_len, uint8_t *response, size_t response_cap) {
    uint32_t appid = 0;
    (void)compat_proto_decode_get_tools_req(request, request_len, &appid);

    void *compat_mgr = atomic_load_explicit(&g_compat_webui.ctx->compat_mgr, memory_order_acquire);
    char default_tool[TOOL_NAME_MAX] = "";
    char selected_tool[TOOL_NAME_MAX] = "";
    CompatToolEntry tools[MAX_COMPAT_TOOLS];
    size_t tool_count = 0;
    const CompatToolsLayout tools_layout = {
        .vec_offset = loc()->tools_vec_offset,
        .elems_offset = loc()->tools_vec_elems_offset,
        .count_offset = loc()->tools_vec_count_offset,
        .entry_stride = loc()->tool_entry_stride,
        .name_offset = loc()->tool_name_offset,
        .display_name_offset = loc()->tool_display_name_offset,
    };
    const CompatMappingsLayout mappings_layout = {
        .map_offset = loc()->mappings_map_offset,
        .nodes_offset = loc()->map_nodes_offset,
        .count_offset = loc()->map_count_offset,
        .node_stride = loc()->map_node_stride,
        .key_offset = layout()->map_node_key_offset,
        .val_offset = loc()->map_node_val_offset,
        .name_offset = layout()->mapping_name_offset,
    };
    if (compat_mgr) {
        compat_webui_layout_mapped_tool(compat_mgr, &mappings_layout, 0, default_tool, sizeof(default_tool));
        if (appid != 0) {
            compat_webui_layout_mapped_tool(compat_mgr, &mappings_layout, appid, selected_tool, sizeof(selected_tool));
        } else {
            snprintf(selected_tool, sizeof(selected_tool), "%s", default_tool);
        }
        tool_count =
            compat_webui_layout_tools(compat_mgr, &tools_layout, default_tool, selected_tool, tools, MAX_COMPAT_TOOLS);
    }
    return compat_proto_encode_get_tools_resp(response, response_cap, tools, tool_count, selected_tool, default_tool);
}

static bool specify_compat_tool(const uint8_t *request, size_t request_len) {
    uint32_t appid = 0;
    char tool[TOOL_NAME_MAX];
    void *compat_mgr = atomic_load_explicit(&g_compat_webui.ctx->compat_mgr, memory_order_acquire);
    if (!compat_mgr || !compat_proto_decode_specify_req(request, request_len, &appid, tool, sizeof(tool))) {
        return false;
    }
    g_compat_webui.orig_specify_tool(compat_mgr, appid, tool, "", layout()->specify_priority);
    notify_state_changed();
    gluon_log_info("compat_webui: app %u now uses '%s'", appid, tool);
    return true;
}

/* Builds Steam's reply message for request, with payload as its body, and sends it. */
static void send_reply(void *request, const uint8_t *payload, int payload_len, int eresult) {
    const CompatWebuiAnchor *w = anchor();
    const CompatWebuiUnverifiedLayout *l = layout();
    uint8_t *reply = g_compat_webui.operator_new(w->reply_alloc_size); /* C++ operator new: throws, never NULL */
    g_compat_webui.reply_construct(reply, (int)w->reply_msg_type, request);

    uint8_t *header = *(uint8_t **)(reply + loc()->msg_header_offset);
    if (header) {
        *(uint32_t *)(header + l->hdr_eresult_offset) = (uint32_t)eresult;
        *(uint32_t *)(header + l->hdr_flags_offset) |= l->hdr_flags_mask;
    }
    if (payload_len > 0) {
        g_compat_webui.vector_set_count(reply + w->msg_body_vec_offset, payload_len);
        uint8_t *body = *(uint8_t **)(reply + w->msg_body_vec_offset);
        if (body && *(int32_t *)body == payload_len) {
            memcpy(body + REPLY_BODY_LENGTH_PREFIX, payload, (size_t)payload_len);
        } else {
            gluon_log_error("compat_webui: reply body has an unexpected layout; sending it empty");
        }
    }
    g_compat_webui.async_send(reply, *(uint32_t *)(reply + l->msg_type_offset));
    void **vtable = *(void ***)reply;
    ((void (*)(void *))vtable[l->vtable_dtor_slot])(reply);
}

/* Answers the CompatManager routes; returns false for any other target so Steam handles it. */
static bool answer(uint8_t *request, const char *target) {
    if (strcmp(target, "CompatManager.GetCompatTools#1") == 0) {
        uint8_t response[RESPONSE_MAX_BYTES];
        int len = get_compat_tools(g_compat_webui.body_data(request), g_compat_webui.body_size(request), response,
                                   sizeof(response));
        send_reply(request, response, len > 0 ? len : 0, len >= 0 ? ERESULT_OK : ERESULT_FAIL);
        return true;
    }
    if (strcmp(target, "CompatManager.SpecifyCompatTool#1") == 0) {
        bool ok = specify_compat_tool(g_compat_webui.body_data(request), g_compat_webui.body_size(request));
        send_reply(request, NULL, 0, ok ? ERESULT_OK : ERESULT_FAIL);
        return true;
    }
    return false;
}

static void hook_dispatch_msg(void *dispatcher, void *net_pkt) {
    const CompatWebuiUnverifiedLayout *l = layout();
    uint8_t request[ANCHOR_WEBUI_REQ_STACK_MAX];
    memset(request, 0, l->req_msg_stack_size);
    g_compat_webui.message_from_packet(request, net_pkt);

    bool answered = false;
    const uint8_t *header = *(const uint8_t *const *)(request + loc()->msg_header_offset);
    if ((request[loc()->req_invalid_offset] & 1) == 0 && header) {
        uint64_t target = *(const uint64_t *)(header + loc()->hdr_target_name_offset);
        answered = answer(request, compat_webui_layout_tagged_string(target, loc()->cpp_string_sso_flag_offset));
    }
    g_compat_webui.message_destroy(request);
    if (!answered) g_compat_webui.orig_dispatch_msg(dispatcher, net_pkt);
}

/* Remembers the WebUI transport, which NotifyStateChanged is broadcast on. */
static void hook_recvpkt(void *transport, void *net_pkt) {
    atomic_store_explicit(&g_compat_webui.ctx->webui_transport, transport, memory_order_release);
    g_compat_webui.orig_recvpkt(transport, net_pkt);
}

/* Steam changes mappings itself too (for example from a game's properties); the UI must hear about those as well. */
static void hook_specify_tool(void *compat_mgr, uint32_t appid, const char *tool, const char *config, int priority) {
    g_compat_webui.orig_specify_tool(compat_mgr, appid, tool, config, priority);
    notify_state_changed();
}

static void resolve_steam_functions(const MachoImage *sc, const CompatWebuiLoc *loc) {
    g_compat_webui.message_from_packet = (void (*)(void *, void *))macho_image_ptr(sc, loc->msg_ctor_pkt_vm);
    g_compat_webui.body_data = (const uint8_t *(*)(void *))macho_image_ptr(sc, loc->msg_body_data_vm);
    g_compat_webui.body_size = (size_t (*)(void *))macho_image_ptr(sc, loc->msg_body_size_vm);
    g_compat_webui.message_destroy = (void (*)(void *))macho_image_ptr(sc, loc->msg_dtor_vm);
    g_compat_webui.reply_construct = (void (*)(void *, int, void *))macho_image_ptr(sc, loc->msg_ctor_reply_vm);
    g_compat_webui.operator_new = (void *(*)(size_t))macho_image_ptr(sc, loc->op_new_vm);
    g_compat_webui.vector_set_count = (void (*)(void *, int))macho_image_ptr(sc, loc->vec_set_count_vm);
    g_compat_webui.broadcast_notification =
        (void (*)(void *, const char *, void *))macho_image_ptr(sc, loc->broadcast_vm);
    g_compat_webui.async_send = (bool (*)(void *, uint32_t))macho_image_ptr(sc, loc->async_send_vm);
}

static const char *not_located(const SteamclientCtx *ctx) {
    return ctx->compat_webui.failure;
}

static bool install(const EnablerConfig *cfg, SteamclientCtx *ctx, char *detail, size_t detail_cap) {
    (void)cfg;
    const CompatWebuiLoc *loc = &ctx->compat_webui;
    g_compat_webui.ctx = ctx;
    build_empty_message_vtable();
    resolve_steam_functions(&ctx->sc, loc);
    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, loc->dispatch_vm), (void *)hook_dispatch_msg,
         (void **)&g_compat_webui.orig_dispatch_msg, "BDispatchMessage"},
        {macho_image_ptr(&ctx->sc, loc->recvpkt_vm), (void *)hook_recvpkt, (void **)&g_compat_webui.orig_recvpkt,
         "RecvPkt"},
        {macho_image_ptr(&ctx->sc, loc->specify_vm), (void *)hook_specify_tool,
         (void **)&g_compat_webui.orig_specify_tool, "InternalSpecifyCompatTool"},
    };
    if (!enabler_install_hooks(specs, sizeof(specs) / sizeof(specs[0]), detail, detail_cap)) return false;
    snprintf(detail, detail_cap, "dispatch=0x%llx specify=0x%llx", (unsigned long long)loc->dispatch_vm,
             (unsigned long long)loc->specify_vm);
    return true;
}

/* compat_webui reads the compatibility manager that compat_enable's hook captures. */
const SteamclientFeature feat_compat_webui = {"compat_webui", "compat_enable", not_located, install};
