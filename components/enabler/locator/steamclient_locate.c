#include "locator/steamclient_locate.h"

#include <stdio.h>
#include <string.h>

enum {
    CTOR_CSET_PATTERN_BYTES = 12,
    CTOR_CSET_INSN_OFFSET = 4,
    CTOR_CMP_INSN_OFFSET = 8,
    CTOR_BL_INSN_OFFSET = 12,
    OSLIST_MAX_XREF_CANDIDATES = 32,
    DISPATCH_REQUIRED_HELPER_CALLS = 4,
    VEC_SET_COUNT_BL_LOOKAHEAD = 16,
    SMALL_XREF_CAP = 2,
};

bool enabler_dependency_status(EnablerFeatureState dep_state, const char *dep_name,
                               bool *out_should_skip, char *detail, size_t detail_cap) {
    if (out_should_skip) *out_should_skip = false;
    if (dep_state == FEAT_STATE_OK) {
        if (detail && detail_cap > 0) detail[0] = '\0';
        return true;
    }
    bool disabled = (dep_state == FEAT_STATE_DISABLED);
    if (out_should_skip) *out_should_skip = disabled;
    if (detail && detail_cap > 0) {
        snprintf(detail, detail_cap, "dependency %s %s",
                 dep_name ? dep_name : "unknown", disabled ? "disabled" : "failed");
    }
    return false;
}

static uint32_t decode_flag_offset(const MachoImage *sc, uint64_t func_vm, uint64_t xref_pc,
                                   const CompatEnableAnchor *anchor) {
    if (!sc || xref_pc < func_vm || xref_pc < sc->text_vmaddr || xref_pc >= sc->text_vmaddr + sc->text_size) {
        return 0;
    }
    uint64_t limit = xref_pc + anchor->flag_scan_window;
    if (limit > sc->text_vmaddr + sc->text_size) limit = sc->text_vmaddr + sc->text_size;

    for (uint64_t pc = xref_pc; pc < limit; pc += ARM64_INSN_BYTES) {
        uint32_t insn = macho_read_u32_vm(sc, pc);
        if (macho_is_ret(insn)) break;
        uint8_t rt = 0, rn = 0;
        uint32_t imm = 0;
        if (macho_decode_ldrb_imm(insn, &rt, &rn, &imm) &&
            rn >= ARM64_CALLEE_SAVED_FIRST && rn <= ARM64_CALLEE_SAVED_LAST &&
            imm == anchor->flag_offset) {
            return imm;
        }
    }
    return 0;
}

static bool find_ctor_cset_site(const MachoImage *sc, uint64_t func_vm, uint32_t flag_offset,
                                uint32_t ctor_scan_back, uint64_t *out_pc, uint8_t *out_rt) {
    if (!sc || func_vm <= sc->text_vmaddr + CTOR_CSET_PATTERN_BYTES) return false;
    uint64_t min_start = sc->text_vmaddr + CTOR_CSET_PATTERN_BYTES;
    uint64_t scan_start = func_vm > sc->text_vmaddr + ctor_scan_back ? func_vm - ctor_scan_back : min_start;
    uint64_t match_pc = 0;
    uint8_t match_rt = 0;
    int matches = 0;

    for (uint64_t pc = scan_start; pc < func_vm; pc += ARM64_INSN_BYTES) {
        uint8_t rt = 0, rn = 0;
        uint32_t imm12 = 0;
        if (!macho_decode_strb_imm(macho_read_u32_vm(sc, pc), &rt, &rn, &imm12)) continue;
        if (imm12 != flag_offset || rn < ARM64_CALLEE_SAVED_FIRST || rn > ARM64_CALLEE_SAVED_LAST) continue;

        uint32_t prev_cset = macho_read_u32_vm(sc, pc - CTOR_CSET_INSN_OFFSET);
        uint32_t prev_cmp = macho_read_u32_vm(sc, pc - CTOR_CMP_INSN_OFFSET);
        uint32_t prev_bl = macho_read_u32_vm(sc, pc - CTOR_BL_INSN_OFFSET);
        uint64_t bl_target = 0;
        if (macho_is_cset_eq(prev_cset, rt) && macho_is_cmp_w0_zero(prev_cmp) &&
            macho_decode_bl(prev_bl, pc - CTOR_BL_INSN_OFFSET, &bl_target)) {
            match_pc = pc - CTOR_CSET_INSN_OFFSET;
            match_rt = rt;
            matches++;
        }
    }
    if (matches != 1) return false;
    *out_pc = match_pc;
    *out_rt = match_rt;
    return true;
}

bool steamclient_locate_compat_enable(const MachoImage *sc, const CompatEnableAnchor *anchor, CompatEnableLoc *out) {
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    if (!sc || !anchor) {
        out->fail_reason = "invalid arguments";
        return false;
    }

    uint64_t xref_pc = 0;
    uint64_t func_vm = macho_image_find_func_by_string(sc, anchor->string, anchor->prologue_scan_back, &xref_pc);
    if (!func_vm) {
        out->fail_reason = "anchor not found";
        return false;
    }

    uint32_t flag_offset = decode_flag_offset(sc, func_vm, xref_pc, anchor);
    if (flag_offset == 0) {
        out->fail_reason = "flag offset mismatch";
        return false;
    }

    out->ok = true;
    out->func_vm = func_vm;
    out->flag_offset = flag_offset;
    (void)find_ctor_cset_site(sc, func_vm, flag_offset, anchor->ctor_scan_back, &out->ctor_cset_vm,
                              &out->ctor_cset_reg);
    return true;
}

static bool verify_called_from(const MachoImage *sc, uint64_t caller_vm, uint32_t scan_window, uint64_t target_vm) {
    if (!caller_vm || caller_vm < sc->text_vmaddr || caller_vm >= sc->text_vmaddr + sc->text_size) {
        return false;
    }
    uint64_t limit = caller_vm + scan_window;
    if (limit > sc->text_vmaddr + sc->text_size) limit = sc->text_vmaddr + sc->text_size;

    for (uint64_t pc = caller_vm; pc < limit; pc += ARM64_INSN_BYTES) {
        uint32_t insn = macho_read_u32_vm(sc, pc);
        if (macho_is_ret(insn)) break;
        uint64_t target = 0;
        if (macho_decode_bl(insn, pc, &target) && target == target_vm) {
            return true;
        }
    }
    return false;
}

bool steamclient_locate_oslist_override(const MachoImage *sc, const OslistOverrideAnchor *anchor,
                                        uint64_t compat_enable_vm, OslistOverrideLoc *out) {
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    if (!sc || !anchor) {
        out->fail_reason = "invalid arguments";
        return false;
    }

    uint64_t str_vm = macho_image_find_string(sc, anchor->string);
    if (!str_vm) {
        out->fail_reason = "anchor not found";
        return false;
    }

    uint64_t pcs[OSLIST_MAX_XREF_CANDIDATES];
    size_t n = macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm,
                                         pcs, OSLIST_MAX_XREF_CANDIDATES);
    if (n == 0) {
        out->fail_reason = "anchor not found";
        return false;
    }

    for (size_t i = 0; i < n; i++) {
        uint64_t cand = macho_find_prologue_back(sc->text, sc->text_size, sc->text_vmaddr,
                                                 pcs[i], anchor->prologue_scan_back);
        if (cand && verify_called_from(sc, compat_enable_vm, anchor->caller_scan_window, cand)) {
            out->ok = true;
            out->func_vm = cand;
            return true;
        }
    }

    out->fail_reason = "caller check failed";
    return false;
}

static bool resolve_dispatch_helpers(const MachoImage *sc, uint64_t dispatch_vm, const CompatWebuiAnchor *w,
                                     CompatWebuiLoc *out) {
    if (dispatch_vm < sc->text_vmaddr ||
        dispatch_vm + w->dispatch_helper_window + ARM64_INSN_BYTES > sc->text_vmaddr + sc->text_size) {
        return false;
    }
    uint64_t add_sp_bls[DISPATCH_REQUIRED_HELPER_CALLS] = {0};
    size_t add_sp_count = 0;

    for (uint64_t pc = dispatch_vm; pc < dispatch_vm + w->dispatch_helper_window; pc += ARM64_INSN_BYTES) {
        uint32_t insn = macho_read_u32_vm(sc, pc);
        uint64_t t = 0;
        if (!macho_decode_bl(macho_read_u32_vm(sc, pc + ARM64_INSN_BYTES), pc + ARM64_INSN_BYTES, &t)) continue;

        uint8_t rd = 0, rn = 0;
        uint32_t imm = 0;
        if (macho_decode_add_imm(insn, &rd, &rn, &imm) && rd == 0 && rn == ARM64_REG_SP &&
            imm == w->dispatch_stack_offset && add_sp_count < DISPATCH_REQUIRED_HELPER_CALLS) {
            add_sp_bls[add_sp_count++] = t;
        } else if (!out->msg_ctor_reply_vm && macho_decode_mov_imm16(insn, &rd, &imm) &&
                   rd == 1 && imm == w->reply_msg_type) {
            out->msg_ctor_reply_vm = t;
            out->reply_msg_type = imm;
        } else if (!out->op_new_vm && macho_decode_mov_imm16(insn, &rd, &imm) &&
                   rd == 0 && imm == w->reply_alloc_size) {
            out->op_new_vm = t;
            out->reply_alloc_size = imm;
        }
    }

    if (add_sp_count < DISPATCH_REQUIRED_HELPER_CALLS || !out->msg_ctor_reply_vm || !out->op_new_vm) return false;
    out->msg_ctor_pkt_vm = add_sp_bls[0];
    out->msg_body_data_vm = add_sp_bls[1];
    out->msg_body_size_vm = add_sp_bls[2];
    out->msg_dtor_vm = add_sp_bls[3];
    return true;
}

static bool resolve_vec_set_count(const MachoImage *sc, const CompatWebuiAnchor *w, CompatWebuiLoc *out) {
    uint64_t str_vm = macho_image_find_string(sc, w->serialize_body_string);
    if (!str_vm) return false;
    uint64_t pcs[SMALL_XREF_CAP];
    if (macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, SMALL_XREF_CAP) == 0) {
        return false;
    }
    uint64_t func_vm = macho_find_prologue_back(sc->text, sc->text_size, sc->text_vmaddr,
                                                pcs[0], w->serialize_body_scan_back);
    if (!func_vm) return false;

    for (uint64_t pc = func_vm; pc < pcs[0]; pc += ARM64_INSN_BYTES) {
        uint8_t rd = 0, rn = 0;
        uint32_t imm = 0;
        if (!macho_decode_add_imm(macho_read_u32_vm(sc, pc), &rd, &rn, &imm) ||
            rd != 0 || imm != w->msg_body_vec_offset) {
            continue;
        }
        for (uint64_t bpc = pc + ARM64_INSN_BYTES; bpc <= pc + VEC_SET_COUNT_BL_LOOKAHEAD && bpc < pcs[0];
             bpc += ARM64_INSN_BYTES) {
            uint64_t t = 0;
            if (macho_decode_bl(macho_read_u32_vm(sc, bpc), bpc, &t)) {
                out->vec_set_count_vm = t;
                out->msg_body_vec_offset = imm;
                return true;
            }
        }
    }
    return false;
}

static uint32_t decode_validate_field_offset(const MachoImage *sc, const char *field_str, uint32_t expected) {
    uint64_t str_vm = macho_image_find_string(sc, field_str);
    if (!str_vm) return 0;
    uint64_t pcs[SMALL_XREF_CAP];
    if (macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, SMALL_XREF_CAP) == 0) {
        return 0;
    }
    if (pcs[0] + (ARM64_INSN_BYTES * 2) > sc->text_vmaddr + sc->text_size) return 0;

    uint32_t insn = macho_read_u32_vm(sc, pcs[0] + ARM64_INSN_BYTES);
    uint8_t rd = 0, rn = 0;
    uint32_t imm = 0;
    if (macho_decode_add_imm(insn, &rd, &rn, &imm) && rd == 0 &&
        rn >= ARM64_CALLEE_SAVED_FIRST && rn <= ARM64_CALLEE_SAVED_LAST && imm == expected) {
        return imm;
    }
    return 0;
}

bool steamclient_locate_compat_webui(const MachoImage *sc, const CompatWebuiAnchor *w, CompatWebuiLoc *out) {
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    if (!sc || !w) {
        out->fail_reason = "invalid arguments";
        return false;
    }

    out->dispatch_vm = macho_image_find_func_by_string(sc, w->dispatch_string, w->dispatch_scan_back, NULL);
    out->recvpkt_vm = macho_image_find_func_by_string(sc, w->recvpkt_string, w->recvpkt_scan_back, NULL);
    out->broadcast_vm = macho_image_find_func_by_string(sc, w->broadcast_string, w->broadcast_scan_back, NULL);
    out->specify_vm = macho_image_find_func_by_string(sc, w->specify_string, w->specify_scan_back, NULL);
    out->async_send_vm = macho_image_find_func_by_string(sc, w->async_send_string, w->async_send_scan_back, NULL);

    if (!out->dispatch_vm || !out->recvpkt_vm || !out->broadcast_vm || !out->specify_vm || !out->async_send_vm ||
        !resolve_dispatch_helpers(sc, out->dispatch_vm, w, out) ||
        !resolve_vec_set_count(sc, w, out)) {
        out->fail_reason = "anchor not found";
        return false;
    }

    out->tools_vec_offset = decode_validate_field_offset(sc, w->tools_vec_string, w->tools_vec_offset);
    out->mappings_map_offset = decode_validate_field_offset(sc, w->mappings_map_string, w->mappings_map_offset);
    if (out->tools_vec_offset == 0 || out->mappings_map_offset == 0) {
        out->fail_reason = "field offset mismatch";
        return false;
    }

    out->ok = true;
    return true;
}

static uint64_t find_terminate_branch_in_action(const MachoImage *sc, uint64_t action_fn,
                                                const TerminateAnchor *anchor, uint64_t text_end) {
    uint64_t action_limit = action_fn + anchor->action_scan_window;
    if (action_limit > text_end) action_limit = text_end;
    for (uint64_t apc = action_fn; apc + ARM64_INSN_BYTES <= action_limit; apc += ARM64_INSN_BYTES) {
        uint8_t rd = 0;
        uint32_t imm = 0;
        if (!macho_decode_mov_imm16(macho_read_u32_vm(sc, apc), &rd, &imm) || imm != anchor->kill_timeout_ms) {
            continue;
        }
        uint64_t b_end = apc + anchor->branch_lookahead + ARM64_INSN_BYTES;
        if (b_end > action_limit) b_end = action_limit;
        for (uint64_t bpc = apc + ARM64_INSN_BYTES; bpc + ARM64_INSN_BYTES <= b_end;
             bpc += ARM64_INSN_BYTES) {
            uint64_t term_fn = 0;
            if (macho_decode_b(macho_read_u32_vm(sc, bpc), bpc, &term_fn) &&
                term_fn >= sc->text_vmaddr && term_fn + ARM64_INSN_BYTES <= text_end &&
                macho_is_prologue_start(macho_read_u32_vm(sc, term_fn))) {
                return term_fn;
            }
        }
    }
    return 0;
}

bool steamclient_locate_terminate(const MachoImage *sc, const TerminateAnchor *anchor, TerminateLoc *out) {
    if (!out) return false;
    memset(out, 0, sizeof(*out));
    if (!sc || !anchor) {
        out->fail_reason = "invalid arguments";
        return false;
    }

    uint64_t step_func = macho_image_find_func_by_string(sc, anchor->string, anchor->prologue_scan_back, NULL);
    if (!step_func) {
        out->fail_reason = "anchor not found";
        return false;
    }

    uint64_t text_end = sc->text_vmaddr + sc->text_size;
    for (uint64_t pc = step_func; pc < step_func + anchor->step_scan_window && pc + ARM64_INSN_BYTES <= text_end;
         pc += ARM64_INSN_BYTES) {
        uint64_t action_fn = 0;
        if (!macho_decode_bl(macho_read_u32_vm(sc, pc), pc, &action_fn)) continue;
        if (action_fn < sc->text_vmaddr || action_fn >= text_end) continue;

        uint64_t term_fn = find_terminate_branch_in_action(sc, action_fn, anchor, text_end);
        if (term_fn != 0) {
            out->ok = true;
            out->func_vm = term_fn;
            return true;
        }
    }

    out->fail_reason = "anchor not found";
    return false;
}

void steamclient_locate_all(const MachoImage *sc, const AnchorDB *db, SteamclientCtx *ctx) {
    if (!ctx) return;
    memset(ctx, 0, sizeof(*ctx));
    if (!sc || !db) return;

    ctx->sc = *sc;
    ctx->db = db;
    (void)steamclient_locate_compat_enable(sc, &db->compat_enable, &ctx->compat_enable);
    (void)steamclient_locate_oslist_override(sc, &db->oslist_override,
                                             ctx->compat_enable.ok ? ctx->compat_enable.func_vm : 0,
                                             &ctx->oslist_override);
    (void)steamclient_locate_compat_webui(sc, &db->compat_webui, &ctx->compat_webui);
    (void)steamclient_locate_terminate(sc, &db->terminate_fallback, &ctx->terminate);
}
