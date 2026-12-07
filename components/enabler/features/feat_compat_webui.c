#include "features/enabler_features.h"

#include "core/enabler_log.h"
#include "core/enabler_status.h"
#include "dobby.h"
#include "features/compat_proto.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *k_feature = "compat_webui";

/* Resolved C++ helpers inside steamclient.dylib. */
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

static void *g_webui_transport = NULL;
static uint32_t g_tools_vec_offset = 0x320;
static uint32_t g_mappings_map_offset = 0x3f8;

/* Minimal google::protobuf::MessageLite vtable for empty CompatManager.NotifyStateChanged#1 notification. */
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
static void *g_empty_msg_vtable[16] = {
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_type_name,          /* +0x10 */
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_byte_size_long,     /* +0x48 */
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_internal_serialize, /* +0x60 */
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_stub_zero,
    (void *)empty_msg_stub_zero
};

typedef struct {
    void **vtable;
    uint64_t internal_metadata;
} EmptyMessageLite;

static void emit_state_changed_notification(void) {
    if (!g_webui_transport || !fn_broadcast_notification) return;
    EmptyMessageLite msg = { .vtable = g_empty_msg_vtable, .internal_metadata = 0 };
    fn_broadcast_notification(g_webui_transport, "CompatManager.NotifyStateChanged#1", &msg);
    gluon_log_info("compat_webui: emitted CompatManager.NotifyStateChanged#1");
}

static bool is_valid_cstr_ptr(uintptr_t p) {
    return p >= 0x10000ULL && p < 0x0001000000000000ULL;
}

static bool is_valid_obj_ptr(uintptr_t p) {
    return is_valid_cstr_ptr(p) && (p & 7ULL) == 0;
}

static const char *read_tagged_cpp_string(uint64_t tagged_ptr) {
    uintptr_t p = (uintptr_t)(tagged_ptr & ~1ULL);
    if (!is_valid_cstr_ptr(p)) return "";
    const uint8_t *s = (const uint8_t *)p;
    int8_t flag = (int8_t)s[0x17];
    if (flag < 0) {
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

static void find_app_mapping(void *compat_mgr, uint32_t appid, char *out_name, size_t out_size) {
    out_name[0] = '\0';
    if (!is_valid_obj_ptr((uintptr_t)compat_mgr)) return;
    const uint8_t *map = (const uint8_t *)compat_mgr + g_mappings_map_offset;
    const uint8_t *nodes = *(const uint8_t *const *)(map + 0x30);
    int32_t node_count = *(const int32_t *)(map + 0x48);
    if (!is_valid_obj_ptr((uintptr_t)nodes) || node_count <= 0 || node_count > 4096) return;

    for (int32_t i = 0; i < node_count; i++) {
        const uint8_t *node = nodes + (size_t)i * 0x18;
        uint32_t key = *(const uint32_t *)(node + 0x00);
        const void *mapping = *(const void *const *)(node + 0x08);
        if (key == appid && is_valid_obj_ptr((uintptr_t)mapping)) {
            const char *name = read_cpp_str_field(mapping, 0x00);
            if (name[0] != '\0') {
                snprintf(out_name, out_size, "%s", name);
                return;
            }
        }
    }
}

static int handle_get_compat_tools(const uint8_t *req_body, size_t req_len, uint8_t *resp_buf, size_t resp_cap) {
    uint32_t appid = 0;
    (void)compat_proto_decode_get_tools_req(req_body, req_len, &appid);

    void *cm = enabler_get_compat_manager();
    char selected_tool[128];
    char default_tool[128];
    selected_tool[0] = '\0';
    default_tool[0] = '\0';

    if (cm) {
        find_app_mapping(cm, 0, default_tool, sizeof(default_tool));
        if (appid != 0) {
            find_app_mapping(cm, appid, selected_tool, sizeof(selected_tool));
        } else {
            snprintf(selected_tool, sizeof(selected_tool), "%s", default_tool);
        }
    }

    CompatToolEntry entries[128];
    size_t entry_count = 0;
    if (cm) {
        const uint8_t *vec = (const uint8_t *)cm + g_tools_vec_offset;
        const uint8_t *elems = *(const uint8_t *const *)(vec + 0x00);
        int32_t count = *(const int32_t *)(vec + 0x10);
        gluon_log_info("compat_webui: cm=%p vec+0x%x elems=%p count=%d default='%s' selected='%s'",
                       cm, g_tools_vec_offset, elems, count, default_tool, selected_tool);
        if (is_valid_obj_ptr((uintptr_t)elems) && count > 0 && count <= 128) {
            for (int32_t i = 0; i < count; i++) {
                const uint8_t *t = elems + (size_t)i * 0x138;
                const char *name = read_cpp_str_field(t, 0x40);
                const char *display = read_cpp_str_field(t, 0x50);
                if (name[0] == '\0') continue;
                entries[entry_count].name = name;
                entries[entry_count].display_name = display[0] != '\0' ? display : name;
                entries[entry_count].is_default = (default_tool[0] != '\0' && strcmp(name, default_tool) == 0);
                const char *active_cmp = selected_tool[0] != '\0' ? selected_tool : default_tool;
                entries[entry_count].is_active = (active_cmp[0] != '\0' && strcmp(name, active_cmp) == 0);
                entries[entry_count].is_legacy = false;
                entries[entry_count].is_incompatible = false;
                entry_count++;
            }
        }
    }

    return compat_proto_encode_get_tools_resp(resp_buf, resp_cap, entries, entry_count, selected_tool, default_tool);
}

static int handle_specify_compat_tool(const uint8_t *req_body, size_t req_len) {
    uint32_t appid = 0;
    char tool_name[128];
    if (!compat_proto_decode_specify_req(req_body, req_len, &appid, tool_name, sizeof(tool_name))) {
        return -1;
    }
    void *cm = enabler_get_compat_manager();
    if (!cm || !orig_specify_tool) return -1;
    orig_specify_tool(cm, appid, tool_name, "", 250);
    emit_state_changed_notification();
    gluon_log_info("compat_webui: SpecifyCompatTool appid=%u tool=%s", appid, tool_name);
    return 0;
}

static void send_webui_response(void *req_msg, const uint8_t *resp_bytes, int resp_len, int eresult) {
    void *resp = fn_op_new(0x60);
    if (!resp) return;
    fn_msg_ctor_reply(resp, 147, req_msg);

    uint8_t *hdr = *(uint8_t **)((uint8_t *)resp + 0x30);
    if (hdr) {
        *(uint32_t *)(hdr + 0x110) = (uint32_t)eresult;
        *(uint32_t *)(hdr + 0x14) |= 0x60u;
    }
    if (resp_len > 0 && resp_bytes) {
        /* steamclient's m_ReplacementBody.SetCount(n) (0x117b064 in build 1794536281) allocates n + 4 bytes
         * (`0x117b0b8: add x1, x8, #4`) and stores `n` at body[0..3] (`0x117b0d0: str w19, [x0]`). */
        fn_vec_set_count((uint8_t *)resp + 0x50, resp_len);
        uint8_t *body = *(uint8_t **)((uint8_t *)resp + 0x50);
        if (body) {
            if (*(int32_t *)body != (int32_t)resp_len) {
                gluon_log_error("compat_webui: unexpected m_ReplacementBody prefix %d != %d",
                                *(int32_t *)body, resp_len);
            } else {
                memcpy(body + 4, resp_bytes, (size_t)resp_len);
            }
        }
    }

    uint32_t msg_type = *(uint32_t *)((uint8_t *)resp + 0x20);
    bool sent = fn_async_send(resp, msg_type);
    gluon_log_info("compat_webui: send_webui_response len=%d eresult=%d sent=%d", resp_len, eresult, (int)sent);

    /* Virtual destructor at vtable[1]. */
    void **vt = *(void ***)resp;
    if (vt && vt[1]) {
        ((void (*)(void *))vt[1])(resp);
    }
}

static void hook_dispatch_msg(void *dispatcher, void *net_pkt) {
    uint8_t req_msg[0x120];
    memset(req_msg, 0, sizeof(req_msg));
    fn_msg_ctor_pkt(req_msg, net_pkt);

    /* Check invalid bit 0 at req_msg + 0x1b (mirrors BDispatchMessage <+56>). */
    if ((req_msg[0x1b] & 1) == 0) {
        const uint8_t *hdr = *(const uint8_t *const *)(req_msg + 0x30);
        if (hdr) {
            uint64_t tagged_name = *(const uint64_t *)(hdr + 0x40);
            const char *target = read_tagged_cpp_string(tagged_name);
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
                fn_msg_dtor(req_msg);
                return;
            }
            if (strcmp(target, "CompatManager.SpecifyCompatTool#1") == 0) {
                const uint8_t *body = fn_msg_body_data(req_msg);
                size_t body_len = fn_msg_body_size(req_msg);
                int rc = handle_specify_compat_tool(body, body_len);
                send_webui_response(req_msg, NULL, 0, rc == 0 ? 1 : 2);
                fn_msg_dtor(req_msg);
                return;
            }
        }
    }

    fn_msg_dtor(req_msg);
    if (orig_dispatch_msg) orig_dispatch_msg(dispatcher, net_pkt);
}

static void hook_recvpkt(void *transport, void *net_pkt) {
    g_webui_transport = transport;
    if (orig_recvpkt) orig_recvpkt(transport, net_pkt);
}

static void hook_specify_tool(void *compat_mgr, uint32_t appid, const char *tool_name, const char *config,
                              int priority) {
    if (!orig_specify_tool) return;
    orig_specify_tool(compat_mgr, appid, tool_name, config, priority);
    emit_state_changed_notification();
}

static uint32_t read_u32(const MachoImage *sc, uint64_t vm) {
    const uint8_t *p = sc->text + (size_t)(vm - sc->text_vmaddr);
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static bool resolve_dispatch_helpers(const MachoImage *sc, uint64_t dispatch_vm) {
    if (dispatch_vm < sc->text_vmaddr || dispatch_vm + 800 > sc->text_vmaddr + sc->text_size) return false;
    uint64_t add_sp20_bls[4] = {0};
    size_t add_sp20_count = 0;
    uint64_t op_new_vm = 0;
    uint64_t reply_ctor_vm = 0;

    for (uint64_t pc = dispatch_vm; pc < dispatch_vm + 780; pc += 4) {
        uint32_t insn = read_u32(sc, pc);
        uint32_t next = read_u32(sc, pc + 4);
        /* Match `add x0, sp, #0x20` (`0x910083e0`) followed by `bl`. */
        if (insn == 0x910083e0u) {
            uint64_t t = 0;
            if (macho_decode_bl(next, pc + 4, &t) && add_sp20_count < 4) {
                add_sp20_bls[add_sp20_count++] = t;
            }
        }
        /* Match `mov w1, #0x93` (`0x52801261`) followed by `bl` (reply ctor). */
        if (!reply_ctor_vm && insn == 0x52801261u) {
            uint64_t t = 0;
            if (macho_decode_bl(next, pc + 4, &t)) reply_ctor_vm = t;
        }
        /* Match `mov w0, #0x60` (`0x52800c00`) followed by `bl` (operator new). */
        if (!op_new_vm && insn == 0x52800c00u) {
            uint64_t t = 0;
            if (macho_decode_bl(next, pc + 4, &t)) op_new_vm = t;
        }
    }

    if (add_sp20_count < 4 || !reply_ctor_vm || !op_new_vm) return false;
    fn_msg_ctor_pkt = (void (*)(void *, void *))macho_image_ptr(sc, add_sp20_bls[0]);
    fn_msg_body_data = (const uint8_t *(*)(void *))macho_image_ptr(sc, add_sp20_bls[1]);
    fn_msg_body_size = (size_t (*)(void *))macho_image_ptr(sc, add_sp20_bls[2]);
    fn_msg_dtor = (void (*)(void *))macho_image_ptr(sc, add_sp20_bls[3]);
    fn_msg_ctor_reply = (void (*)(void *, int, void *))macho_image_ptr(sc, reply_ctor_vm);
    fn_op_new = (void *(*)(size_t))macho_image_ptr(sc, op_new_vm);
    return true;
}

static bool resolve_vec_set_count(const MachoImage *sc, const char *serialize_body_str) {
    uint64_t str_vm = macho_image_find_string(sc, serialize_body_str);
    if (!str_vm) return false;
    uint64_t pcs[2];
    if (macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, 2) == 0) return false;
    uint64_t func_vm = macho_find_prologue_back(sc->text, sc->text_size, sc->text_vmaddr, pcs[0], 256);
    if (!func_vm) return false;

    for (uint64_t pc = func_vm; pc < pcs[0]; pc += 4) {
        uint32_t insn = read_u32(sc, pc);
        uint32_t next = read_u32(sc, pc + 4);
        uint8_t rd = 0, rn = 0;
        uint32_t imm = 0;
        if (macho_decode_add_imm(insn, &rd, &rn, &imm) && rd == 0 && imm == 0x50) {
            /* Scan up to 16 bytes ahead for `bl`. */
            for (uint64_t bpc = pc + 4; bpc <= pc + 16 && bpc < pcs[0]; bpc += 4) {
                uint64_t t = 0;
                if (macho_decode_bl(read_u32(sc, bpc), bpc, &t)) {
                    fn_vec_set_count = (void (*)(void *, int))macho_image_ptr(sc, t);
                    return true;
                }
            }
        }
        (void)next;
    }
    return false;
}

static uint32_t decode_validate_field_offset(const MachoImage *sc, const char *field_str) {
    uint64_t str_vm = macho_image_find_string(sc, field_str);
    if (!str_vm) return 0;
    uint64_t pcs[2];
    if (macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, 2) == 0) return 0;
    if (pcs[0] + 8 > sc->text_vmaddr + sc->text_size) return 0;
    uint32_t insn = read_u32(sc, pcs[0] + 4);
    uint8_t rd = 0, rn = 0;
    uint32_t imm = 0;
    if (macho_decode_add_imm(insn, &rd, &rn, &imm) && rd == 0 && rn >= 19 && rn <= 28 &&
        imm >= 0x100 && imm <= 0x1000) {
        return imm;
    }
    return 0;
}

bool feat_compat_webui_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *sc) {
    if (enabler_config_is_disabled(cfg, k_feature)) {
        enabler_status_write_feature(cfg->status_file, k_feature, "skipped", cfg->steam_build, "disabled by env");
        return false;
    }

    uint64_t dispatch_vm = macho_image_find_func_by_string(sc, db->webui_dispatch_str, 768, NULL);
    uint64_t recvpkt_vm = macho_image_find_func_by_string(sc, db->webui_recvpkt_str, 128, NULL);
    uint64_t broadcast_vm = macho_image_find_func_by_string(sc, db->webui_broadcast_str, 256, NULL);
    uint64_t specify_vm = macho_image_find_func_by_string(sc, db->webui_specify_str, 256, NULL);
    uint64_t async_send_vm = macho_image_find_func_by_string(sc, db->webui_async_send_str, 128, NULL);

    if (!dispatch_vm || !recvpkt_vm || !broadcast_vm || !specify_vm || !async_send_vm ||
        !resolve_dispatch_helpers(sc, dispatch_vm) ||
        !resolve_vec_set_count(sc, db->webui_serialize_body_str)) {
        gluon_log_error("compat_webui: failed to resolve WebUI anchors");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "anchor not found");
        return false;
    }

    uint32_t tools_off = decode_validate_field_offset(sc, db->webui_tools_vec_str);
    uint32_t mappings_off = decode_validate_field_offset(sc, db->webui_mappings_map_str);
    if (tools_off == 0 || mappings_off == 0) {
        gluon_log_error("compat_webui: failed to validate field offsets (vec=0x%x map=0x%x)",
                        tools_off, mappings_off);
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "field offset mismatch");
        return false;
    }
    g_tools_vec_offset = tools_off;
    g_mappings_map_offset = mappings_off;

    fn_broadcast_notification = (void (*)(void *, const char *, void *))macho_image_ptr(sc, broadcast_vm);
    fn_async_send = (bool (*)(void *, uint32_t))macho_image_ptr(sc, async_send_vm);

    void *p_dispatch = macho_image_ptr(sc, dispatch_vm);
    void *p_recvpkt = macho_image_ptr(sc, recvpkt_vm);
    void *p_specify = macho_image_ptr(sc, specify_vm);
    if (DobbyHook(p_dispatch, (void *)hook_dispatch_msg, (void **)&orig_dispatch_msg) != 0) {
        orig_dispatch_msg = NULL;
        gluon_log_error("compat_webui: DobbyHook dispatch failed");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }
    if (DobbyHook(p_recvpkt, (void *)hook_recvpkt, (void **)&orig_recvpkt) != 0) {
        DobbyDestroy(p_dispatch);
        orig_dispatch_msg = NULL;
        orig_recvpkt = NULL;
        gluon_log_error("compat_webui: DobbyHook recvpkt failed");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }
    if (DobbyHook(p_specify, (void *)hook_specify_tool, (void **)&orig_specify_tool) != 0) {
        DobbyDestroy(p_recvpkt);
        DobbyDestroy(p_dispatch);
        orig_specify_tool = NULL;
        orig_recvpkt = NULL;
        orig_dispatch_msg = NULL;
        gluon_log_error("compat_webui: DobbyHook specify failed");
        enabler_status_write_feature(cfg->status_file, k_feature, "failed", cfg->steam_build, "DobbyHook failed");
        return false;
    }

    char detail[128];
    snprintf(detail, sizeof(detail), "dispatch=0x%llx specify=0x%llx (vec+0x%x map+0x%x)",
             (unsigned long long)dispatch_vm, (unsigned long long)specify_vm,
             g_tools_vec_offset, g_mappings_map_offset);
    gluon_log_info("compat_webui: %s", detail);
    enabler_status_write_feature(cfg->status_file, k_feature, "ok", cfg->steam_build, detail);
    return true;
}
