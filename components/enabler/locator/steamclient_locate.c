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

/* Whether the function loads its enabled flag (`ldrb` from a callee-saved register) at the anchor's offset. */
static bool reads_flag_at_offset(const MachoImage *sc, uint64_t func_vm, uint64_t xref_pc,
                                 const CompatEnableAnchor *anchor) {
    if (xref_pc < func_vm || xref_pc < sc->text_vmaddr || xref_pc >= sc->text_vmaddr + sc->text_size) {
        return false;
    }
    uint64_t limit = xref_pc + anchor->flag_scan_window;
    if (limit > sc->text_vmaddr + sc->text_size) limit = sc->text_vmaddr + sc->text_size;

    for (uint64_t pc = xref_pc; pc < limit; pc += ARM64_INSN_BYTES) {
        uint32_t insn = macho_read_u32_vm(sc, pc);
        if (macho_is_ret(insn)) break;
        uint8_t rt = 0, rn = 0;
        uint32_t imm = 0;
        if (macho_decode_ldrb_imm(insn, &rt, &rn, &imm) && rn >= ARM64_CALLEE_SAVED_FIRST &&
            rn <= ARM64_CALLEE_SAVED_LAST && imm == anchor->flag_offset) {
            return true;
        }
    }
    return false;
}

static bool find_ctor_cset_site(const MachoImage *sc, uint64_t func_vm, uint32_t flag_offset, uint32_t ctor_scan_back,
                                uint64_t *out_pc, uint8_t *out_rt) {
    if (func_vm <= sc->text_vmaddr + CTOR_CSET_PATTERN_BYTES) return false;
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

const char *steamclient_locate_compat_enable(const MachoImage *sc, const CompatEnableAnchor *anchor,
                                             CompatEnableLoc *out) {
    memset(out, 0, sizeof(*out));

    uint64_t xref_pc = 0;
    uint64_t func_vm = macho_image_find_func_by_string(sc, anchor->string, anchor->prologue_scan_back, &xref_pc);
    if (!func_vm) return "anchor not found";

    if (!reads_flag_at_offset(sc, func_vm, xref_pc, anchor)) return "flag offset mismatch";

    out->func_vm = func_vm;
    (void)find_ctor_cset_site(sc, func_vm, anchor->flag_offset, anchor->ctor_scan_back, &out->ctor_cset_vm,
                              &out->ctor_cset_reg);
    return NULL;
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

const char *steamclient_locate_oslist_override(const MachoImage *sc, const OslistOverrideAnchor *anchor,
                                               uint64_t compat_enable_vm, OslistOverrideLoc *out) {
    memset(out, 0, sizeof(*out));

    uint64_t str_vm = macho_image_find_string(sc, anchor->string);
    if (!str_vm) return "anchor not found";

    uint64_t pcs[OSLIST_MAX_XREF_CANDIDATES];
    size_t n =
        macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, OSLIST_MAX_XREF_CANDIDATES);
    if (n == 0) return "anchor not found";

    for (size_t i = 0; i < n; i++) {
        uint64_t cand =
            macho_find_prologue_back(sc->text, sc->text_size, sc->text_vmaddr, pcs[i], anchor->prologue_scan_back);
        if (cand && verify_called_from(sc, compat_enable_vm, anchor->caller_scan_window, cand)) {
            out->func_vm = cand;
            return NULL;
        }
    }

    return "caller check failed";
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
        } else if (!out->msg_ctor_reply_vm && macho_decode_mov_imm16(insn, &rd, &imm) && rd == 1 &&
                   imm == w->reply_msg_type) {
            out->msg_ctor_reply_vm = t;
        } else if (!out->op_new_vm && macho_decode_mov_imm16(insn, &rd, &imm) && rd == 0 &&
                   imm == w->reply_alloc_size) {
            out->op_new_vm = t;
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
    uint64_t func_vm =
        macho_find_prologue_back(sc->text, sc->text_size, sc->text_vmaddr, pcs[0], w->serialize_body_scan_back);
    if (!func_vm) return false;

    for (uint64_t pc = func_vm; pc < pcs[0]; pc += ARM64_INSN_BYTES) {
        uint8_t rd = 0, rn = 0;
        uint32_t imm = 0;
        if (!macho_decode_add_imm(macho_read_u32_vm(sc, pc), &rd, &rn, &imm) || rd != 0 ||
            imm != w->msg_body_vec_offset) {
            continue;
        }
        for (uint64_t bpc = pc + ARM64_INSN_BYTES; bpc <= pc + VEC_SET_COUNT_BL_LOOKAHEAD && bpc < pcs[0];
             bpc += ARM64_INSN_BYTES) {
            uint64_t t = 0;
            if (macho_decode_bl(macho_read_u32_vm(sc, bpc), bpc, &t)) {
                out->vec_set_count_vm = t;
                return true;
            }
        }
    }
    return false;
}

/* Whether the code that names field_str addresses it at the expected offset (`add x0, <callee-saved>, #offset`). */
static bool field_at_offset(const MachoImage *sc, const char *field_str, uint32_t expected) {
    uint64_t str_vm = macho_image_find_string(sc, field_str);
    if (!str_vm) return false;
    uint64_t pcs[SMALL_XREF_CAP];
    if (macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, SMALL_XREF_CAP) == 0) {
        return false;
    }
    if (pcs[0] + (ARM64_INSN_BYTES * 2) > sc->text_vmaddr + sc->text_size) return false;

    uint32_t insn = macho_read_u32_vm(sc, pcs[0] + ARM64_INSN_BYTES);
    uint8_t rd = 0, rn = 0;
    uint32_t imm = 0;
    if (macho_decode_add_imm(insn, &rd, &rn, &imm) && rd == 0 && rn >= ARM64_CALLEE_SAVED_FIRST &&
        rn <= ARM64_CALLEE_SAVED_LAST && imm == expected) {
        return true;
    }
    return false;
}

const char *steamclient_locate_compat_webui(const MachoImage *sc, const CompatWebuiAnchor *w, CompatWebuiLoc *out) {
    memset(out, 0, sizeof(*out));

    out->dispatch_vm = macho_image_find_func_by_string(sc, w->dispatch_string, w->dispatch_scan_back, NULL);
    out->recvpkt_vm = macho_image_find_func_by_string(sc, w->recvpkt_string, w->recvpkt_scan_back, NULL);
    out->broadcast_vm = macho_image_find_func_by_string(sc, w->broadcast_string, w->broadcast_scan_back, NULL);
    out->specify_vm = macho_image_find_func_by_string(sc, w->specify_string, w->specify_scan_back, NULL);
    out->async_send_vm = macho_image_find_func_by_string(sc, w->async_send_string, w->async_send_scan_back, NULL);

    if (!out->dispatch_vm || !out->recvpkt_vm || !out->broadcast_vm || !out->specify_vm || !out->async_send_vm ||
        !resolve_dispatch_helpers(sc, out->dispatch_vm, w, out) || !resolve_vec_set_count(sc, w, out)) {
        return "anchor not found";
    }

    if (!field_at_offset(sc, w->tools_vec_string, w->tools_vec_offset) ||
        !field_at_offset(sc, w->mappings_map_string, w->mappings_map_offset)) {
        return "field offset mismatch";
    }
    return NULL;
}

static uint64_t find_terminate_branch_in_action(const MachoImage *sc, uint64_t action_fn, const TerminateAnchor *anchor,
                                                uint64_t text_end) {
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
        for (uint64_t bpc = apc + ARM64_INSN_BYTES; bpc + ARM64_INSN_BYTES <= b_end; bpc += ARM64_INSN_BYTES) {
            uint64_t term_fn = 0;
            if (macho_decode_b(macho_read_u32_vm(sc, bpc), bpc, &term_fn) && term_fn >= sc->text_vmaddr &&
                term_fn + ARM64_INSN_BYTES <= text_end && macho_is_prologue_start(macho_read_u32_vm(sc, term_fn))) {
                return term_fn;
            }
        }
    }
    return 0;
}

const char *steamclient_locate_terminate(const MachoImage *sc, const TerminateAnchor *anchor, TerminateLoc *out) {
    memset(out, 0, sizeof(*out));

    uint64_t step_func = macho_image_find_func_by_string(sc, anchor->string, anchor->prologue_scan_back, NULL);
    if (!step_func) return "anchor not found";

    uint64_t text_end = sc->text_vmaddr + sc->text_size;
    for (uint64_t pc = step_func; pc < step_func + anchor->step_scan_window && pc + ARM64_INSN_BYTES <= text_end;
         pc += ARM64_INSN_BYTES) {
        uint64_t action_fn = 0;
        if (!macho_decode_bl(macho_read_u32_vm(sc, pc), pc, &action_fn)) continue;
        if (action_fn < sc->text_vmaddr || action_fn >= text_end) continue;

        uint64_t term_fn = find_terminate_branch_in_action(sc, action_fn, anchor, text_end);
        if (term_fn != 0) {
            out->func_vm = term_fn;
            return NULL;
        }
    }

    return "kill branch not found";
}

typedef bool (*LdrDecoder)(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset);

static bool reads_offset(const MachoImage *sc, uint64_t from, uint64_t to, LdrDecoder decode, uint32_t offset) {
    uint64_t text_end = sc->text_vmaddr + sc->text_size;
    for (uint64_t pc = from; pc < to && pc + ARM64_INSN_BYTES <= text_end; pc += ARM64_INSN_BYTES) {
        uint32_t found = 0;
        if (decode(macho_read_u32_vm(sc, pc), NULL, NULL, &found) && found == offset) return true;
    }
    return false;
}

static bool adds_offset(const MachoImage *sc, uint64_t from, uint64_t to, uint32_t offset) {
    uint64_t text_end = sc->text_vmaddr + sc->text_size;
    for (uint64_t pc = from; pc < to && pc + ARM64_INSN_BYTES <= text_end; pc += ARM64_INSN_BYTES) {
        uint32_t found = 0;
        if (macho_decode_add_imm(macho_read_u32_vm(sc, pc), NULL, NULL, &found) && found == offset) return true;
    }
    return false;
}

/* `mov wR, #value` followed by `str wR, [xN, #offset]` somewhere in [from, to). */
static bool stores_constant(const MachoImage *sc, uint64_t from, uint64_t to, uint32_t value, uint32_t offset) {
    uint64_t text_end = sc->text_vmaddr + sc->text_size;
    for (uint64_t pc = from; pc < to && pc + 2 * ARM64_INSN_BYTES <= text_end; pc += ARM64_INSN_BYTES) {
        uint8_t mov_rd = 0, str_rt = 0;
        uint32_t imm = 0, found = 0;
        if (macho_decode_mov_imm16(macho_read_u32_vm(sc, pc), &mov_rd, &imm) && imm == value &&
            macho_decode_str_w_imm(macho_read_u32_vm(sc, pc + ARM64_INSN_BYTES), &str_rt, NULL, &found) &&
            str_rt == mov_rd && found == offset) {
            return true;
        }
    }
    return false;
}

/* The stub is the function that logs the failure line; the job proves it is the right one by running it as its
 * threaded GUID-extraction step (it takes the stub's address next to the step's name) and by addressing the GUIDs. */
const char *steamclient_locate_ceg_extract(const MachoImage *sc, const CegExtractAnchor *anchor, CegExtractLoc *out) {
    memset(out, 0, sizeof(*out));

    uint64_t stub = macho_image_find_func_by_string(sc, anchor->stub_string, anchor->stub_scan_back, NULL);
    if (!stub) return "stub anchor not found";
    uint64_t stub_end = stub + anchor->stub_scan_window;
    if (!reads_offset(sc, stub, stub_end, macho_decode_ldr_x_imm, anchor->path_offset)) {
        return "stub does not read the path offset";
    }
    if (!reads_offset(sc, stub, stub_end, macho_decode_ldr_w_imm, anchor->appid_offset)) {
        return "stub does not read the app id offset";
    }

    uint64_t job_str = macho_image_find_string(sc, anchor->job_string);
    uint64_t job_xref = 0;
    if (!job_str || macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, job_str, &job_xref, 1) == 0) {
        return "job anchor not found";
    }
    uint64_t window_start =
        job_xref > sc->text_vmaddr + anchor->job_scan_window ? job_xref - anchor->job_scan_window : sc->text_vmaddr;
    uint64_t stub_ref = 0;
    size_t window_off = (size_t)(window_start - sc->text_vmaddr);
    if (macho_find_adrp_add_xrefs(sc->text + window_off, (size_t)(job_xref - window_start), window_start, stub,
                                  &stub_ref, 1) == 0) {
        return "job does not run the stub";
    }
    uint64_t job_end = job_xref + anchor->job_scan_window;
    if (!adds_offset(sc, job_xref, job_end, anchor->guid_drm_offset) ||
        !adds_offset(sc, job_xref, job_end, anchor->guid_split_offset) ||
        !adds_offset(sc, job_xref, job_end, anchor->guid_merge_offset)) {
        return "job does not address the GUID offsets";
    }

    uint64_t ctor_str = macho_image_find_string(sc, anchor->ctor_string);
    uint64_t ctor_xref = 0;
    if (!ctor_str ||
        macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, ctor_str, &ctor_xref, 1) == 0) {
        return "constructor anchor not found";
    }
    uint64_t ctor_end = ctor_xref + anchor->ctor_scan_window;
    if (!stores_constant(sc, ctor_xref, ctor_end, anchor->native_flags, anchor->flags_offset) ||
        !stores_constant(sc, ctor_xref, ctor_end, anchor->compat_flags, anchor->flags_offset)) {
        return "constructor does not set the download flags";
    }
    out->stub_vm = stub;
    return NULL;
}

void steamclient_locate_all(const MachoImage *sc, const AnchorDB *db, SteamclientCtx *ctx) {
    memset(ctx, 0, sizeof(*ctx));
    ctx->sc = *sc;
    ctx->db = db;
    ctx->compat_enable.failure = steamclient_locate_compat_enable(sc, &db->compat_enable, &ctx->compat_enable);
    /* The oslist override is the function compat_enable's function calls, so it needs that one first. */
    uint64_t compat_enable_vm = ctx->compat_enable.failure ? 0 : ctx->compat_enable.func_vm;
    ctx->oslist_override.failure =
        steamclient_locate_oslist_override(sc, &db->oslist_override, compat_enable_vm, &ctx->oslist_override);
    ctx->compat_webui.failure = steamclient_locate_compat_webui(sc, &db->compat_webui, &ctx->compat_webui);
    ctx->terminate.failure = steamclient_locate_terminate(sc, &db->terminate_fallback, &ctx->terminate);
    ctx->ceg_extract.failure = steamclient_locate_ceg_extract(sc, &db->ceg_extract, &ctx->ceg_extract);
}
