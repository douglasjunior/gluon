#include "locator/steamclient_locate.h"

#include "locator/arm64_values.h"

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
    GUID_COUNT = 3,
    GUID_BYTES = 16,
    GUID_CALL_LOOKAHEAD = 4,
    CTOR_STORE_CAP = 16,
    TOOL_XREF_CAP = 16,
    TOOL_FIELD_ADD_LOOKAHEAD = 4,
    TOOL_FIELD_ADD_RD = 2,
};

/* The values a scan reads for one field: the field is known only when every read gives the same value. */
typedef struct {
    uint32_t value;
    unsigned distinct; /* 0, 1 or 2 (two or more different values) */
} Reading;

static void reading_add(Reading *r, uint32_t value) {
    if (r->distinct == 0) {
        r->value = value;
        r->distinct = 1;
    } else if (r->value != value) {
        r->distinct = 2;
    }
}

/* NULL and *out set when the scan read exactly one distinct value, else the reason it did not. */
static const char *reading_result(const Reading *r, uint32_t *out, const char *none, const char *ambiguous) {
    if (r->distinct == 0) return none;
    if (r->distinct > 1) return ambiguous;
    *out = r->value;
    return NULL;
}

static bool is_callee_saved(uint8_t reg) {
    return reg >= ARM64_CALLEE_SAVED_FIRST && reg <= ARM64_CALLEE_SAVED_LAST;
}

static uint64_t text_end(const MachoImage *sc) {
    return sc->text_vmaddr + sc->text_size;
}

/* The offset of the enabled flag: the function loads it (`ldrb` from a callee-saved register) after it names itself. */
static const char *read_flag_offset(const MachoImage *sc, uint64_t func_vm, uint64_t xref_pc,
                                    const CompatEnableAnchor *anchor, uint32_t *out) {
    const char *none = "flag load not found";
    if (xref_pc < func_vm || xref_pc < sc->text_vmaddr || xref_pc >= text_end(sc)) return none;
    uint64_t limit = xref_pc + anchor->flag_scan_window;
    if (limit > text_end(sc)) limit = text_end(sc);

    Reading flag = {0};
    for (uint64_t pc = xref_pc; pc < limit; pc += ARM64_INSN_BYTES) {
        uint32_t insn = macho_read_u32_vm(sc, pc);
        if (macho_is_ret(insn)) break;
        uint8_t rn = 0;
        uint32_t imm = 0;
        if (macho_decode_ldrb_imm(insn, NULL, &rn, &imm) && is_callee_saved(rn)) reading_add(&flag, imm);
    }
    return reading_result(&flag, out, none, "flag load is ambiguous");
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

    uint32_t flag_offset = 0;
    const char *failure = read_flag_offset(sc, func_vm, xref_pc, anchor, &flag_offset);
    if (failure) return failure;

    out->func_vm = func_vm;
    out->flag_offset = flag_offset;
    (void)find_ctor_cset_site(sc, func_vm, flag_offset, anchor->ctor_scan_back, &out->ctor_cset_vm,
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
        macho_find_address_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, OSLIST_MAX_XREF_CANDIDATES);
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
        uint64_t value = 0;
        if (macho_decode_add_imm(insn, &rd, &rn, &imm) && rd == 0 && rn == ARM64_REG_SP &&
            imm == w->dispatch_stack_offset && add_sp_count < DISPATCH_REQUIRED_HELPER_CALLS) {
            add_sp_bls[add_sp_count++] = t;
        } else if (!out->msg_ctor_reply_vm && macho_decode_mov_wide(insn, &rd, &value) && rd == 1 &&
                   value == w->reply_msg_type) {
            out->msg_ctor_reply_vm = t;
        } else if (!out->op_new_vm && macho_decode_mov_wide(insn, &rd, &value) && rd == 0 &&
                   value == w->reply_alloc_size) {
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
    if (macho_find_address_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, SMALL_XREF_CAP) == 0) {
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

/* The offset of the field the code that names field_str addresses: `add x0, <callee-saved>, #offset` right after the
 * string's address is formed. */
static bool read_field_offset(const MachoImage *sc, const char *field_str, uint32_t *out) {
    uint64_t str_vm = macho_image_find_string(sc, field_str);
    if (!str_vm) return false;
    uint64_t pcs[SMALL_XREF_CAP];
    if (macho_find_address_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, SMALL_XREF_CAP) == 0) {
        return false;
    }
    if (pcs[0] + (ARM64_INSN_BYTES * 2) > text_end(sc)) return false;

    uint32_t insn = macho_read_u32_vm(sc, pcs[0] + ARM64_INSN_BYTES);
    uint8_t rd = 0, rn = 0;
    return macho_decode_add_imm(insn, &rd, &rn, out) && rd == 0 && is_callee_saved(rn);
}

static size_t string_xrefs(const MachoImage *sc, const char *str, uint64_t *pcs, size_t cap) {
    uint64_t str_vm = macho_image_find_string(sc, str);
    if (!str_vm) return 0;
    return macho_find_address_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, cap);
}

/* The first of the references pcs that lies in the function starting at fn, or 0. */
static uint64_t xref_in_function(const MachoImage *sc, const uint64_t *pcs, size_t count, uint64_t fn,
                                 uint32_t scan_back) {
    for (size_t i = 0; i < count; i++) {
        if (macho_find_prologue_back(sc->text, sc->text_size, sc->text_vmaddr, pcs[i], scan_back) == fn) return pcs[i];
    }
    return 0;
}

/* Steam's validator of one element of the tool vector names each field next to its offset; the function that names
 * both fields is it. A field name alone is also used by other validators. */
static const char *find_tool_validator(const MachoImage *sc, const CompatWebuiAnchor *w, uint64_t *out_fn,
                                       uint64_t *out_name_xref, uint64_t *out_display_xref) {
    uint64_t name_pcs[TOOL_XREF_CAP], display_pcs[TOOL_XREF_CAP];
    size_t names = string_xrefs(sc, w->tool_name_field, name_pcs, TOOL_XREF_CAP);
    size_t displays = string_xrefs(sc, w->tool_display_name_field, display_pcs, TOOL_XREF_CAP);
    uint64_t found = 0;
    for (size_t i = 0; i < names; i++) {
        uint64_t fn = macho_find_prologue_back(sc->text, sc->text_size, sc->text_vmaddr, name_pcs[i],
                                               w->tool_validator_scan_back);
        uint64_t display = fn ? xref_in_function(sc, display_pcs, displays, fn, w->tool_validator_scan_back) : 0;
        if (!display || fn == found) continue;
        if (found) return "tool validator is ambiguous";
        found = fn;
        *out_name_xref = name_pcs[i];
        *out_display_xref = display;
    }
    if (!found) return "tool validator not found";
    *out_fn = found;
    return NULL;
}

/* The offset a validator passes with the field name: `add x2, <callee-saved>, #offset` just after the name's address
 * is formed at xref_pc. */
static bool read_validator_field(const MachoImage *sc, uint64_t xref_pc, uint32_t *out) {
    for (unsigned k = 1; k <= TOOL_FIELD_ADD_LOOKAHEAD; k++) {
        uint8_t rd = 0, rn = 0;
        uint32_t imm = 0;
        if (macho_decode_add_imm(macho_read_u32_vm(sc, xref_pc + k * ARM64_INSN_BYTES), &rd, &rn, &imm) &&
            rd == TOOL_FIELD_ADD_RD && is_callee_saved(rn)) {
            *out = imm;
            return true;
        }
    }
    return false;
}

/* The one `bl` to fn in the image: the loop that validates the elements one by one. */
static const char *find_validator_call(const MachoImage *sc, uint64_t fn, uint64_t *out_call) {
    size_t calls = 0;
    for (uint64_t pc = sc->text_vmaddr; pc + ARM64_INSN_BYTES <= text_end(sc); pc += ARM64_INSN_BYTES) {
        uint64_t target = 0;
        if (macho_decode_bl(macho_read_u32_vm(sc, pc), pc, &target) && target == fn) {
            *out_call = pc;
            calls++;
        }
    }
    if (calls == 0) return "tool validator call not found";
    return calls > 1 ? "tool validator call is ambiguous" : NULL;
}

/* The loop passes the validator the address of element i, `add x0, <base>, <offset>`, and steps the offset register
 * by the entry size (`add <offset>, <offset>, #stride`) around the call. */
static const char *read_tool_stride(const MachoImage *sc, uint64_t call_pc, uint32_t window, uint32_t *out) {
    uint64_t lo = call_pc > sc->text_vmaddr + window ? call_pc - window : sc->text_vmaddr;
    uint64_t hi = call_pc + window < text_end(sc) ? call_pc + window : text_end(sc);

    uint32_t element_regs = 0; /* the operands of the last `add x0, xN, xM` before the call */
    for (uint64_t pc = lo; pc < call_pc; pc += ARM64_INSN_BYTES) {
        uint8_t rd = 0, rn = 0, rm = 0;
        if (macho_decode_add_reg(macho_read_u32_vm(sc, pc), &rd, &rn, &rm) && rd == 0) {
            element_regs = (1u << rn) | (1u << rm);
        }
    }
    if (element_regs == 0) return "tool element address not found";

    Reading stride = {0};
    for (uint64_t pc = lo; pc < hi; pc += ARM64_INSN_BYTES) {
        uint8_t rd = 0, rn = 0;
        uint32_t imm = 0;
        if (macho_decode_add_imm(macho_read_u32_vm(sc, pc), &rd, &rn, &imm) && rd == rn && (element_regs >> rd) & 1u) {
            reading_add(&stride, imm);
        }
    }
    return reading_result(&stride, out, "tool stride not found", "tool stride is ambiguous");
}

/* The layout of one tool entry, from the validator of the elements and the loop that calls it. */
static const char *locate_tool_layout(const MachoImage *sc, const CompatWebuiAnchor *w, CompatWebuiLoc *out) {
    uint64_t validator = 0, name_xref = 0, display_xref = 0, call_pc = 0;
    const char *failure = find_tool_validator(sc, w, &validator, &name_xref, &display_xref);
    if (failure) return failure;
    if (!read_validator_field(sc, name_xref, &out->tool_name_offset) ||
        !read_validator_field(sc, display_xref, &out->tool_display_name_offset)) {
        return "tool field offset not found";
    }
    failure = find_validator_call(sc, validator, &call_pc);
    if (!failure) failure = read_tool_stride(sc, call_pc, w->tool_stride_scan_window, &out->tool_entry_stride);
    if (failure) return failure;

    /* Each field is a pointer inside the entry. */
    uint64_t ptr = sizeof(void *);
    if (out->tool_entry_stride > ANCHOR_MAX_STRIDE || out->tool_name_offset + ptr > out->tool_entry_stride ||
        out->tool_display_name_offset + ptr > out->tool_entry_stride) {
        return "tool entry layout is inconsistent";
    }
    return NULL;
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

    if (!read_field_offset(sc, w->tools_vec_string, &out->tools_vec_offset) ||
        !read_field_offset(sc, w->mappings_map_string, &out->mappings_map_offset)) {
        return "field offset not found";
    }
    return locate_tool_layout(sc, w, out);
}

static uint64_t find_terminate_branch_in_action(const MachoImage *sc, uint64_t action_fn, const TerminateAnchor *anchor,
                                                uint64_t text_end) {
    uint64_t action_limit = action_fn + anchor->action_scan_window;
    if (action_limit > text_end) action_limit = text_end;
    for (uint64_t apc = action_fn; apc + ARM64_INSN_BYTES <= action_limit; apc += ARM64_INSN_BYTES) {
        uint8_t rd = 0;
        uint64_t imm = 0;
        if (!macho_decode_mov_wide(macho_read_u32_vm(sc, apc), &rd, &imm) || imm != anchor->kill_timeout_ms) {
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

/* One step of the walk through the stub: which registers still hold the job object after insn, and the loads from it.
 * The object enters in x0; `mov xN, x0` copies it; any other write to a register, a call included, ends it there. */
static uint32_t stub_step(uint32_t insn, uint32_t regs, Reading *path, Reading *appid) {
    uint8_t rt = 0, rn = 0, rm = 0;
    uint32_t offset = 0;
    if (macho_decode_mov_reg(insn, &rt, &rm)) return regs & macho_gpr_bit(rm) ? regs | macho_gpr_bit(rt) : regs;
    if (macho_decode_ldr_x_imm(insn, &rt, &rn, &offset) && (regs & macho_gpr_bit(rn))) reading_add(path, offset);
    if (macho_decode_ldr_w_imm(insn, &rt, &rn, &offset) && (regs & macho_gpr_bit(rn))) reading_add(appid, offset);
    return regs & ~macho_insn_written_gprs(insn);
}

/* The path and app id offsets the stub reads from the job it is called with. */
static const char *read_stub_fields(const MachoImage *sc, uint64_t stub, uint64_t stub_end, CegExtractLoc *out) {
    Reading path = {0}, appid = {0};
    uint32_t regs = 1u << 0;
    for (uint64_t pc = stub; pc < stub_end && pc + ARM64_INSN_BYTES <= text_end(sc); pc += ARM64_INSN_BYTES) {
        regs = stub_step(macho_read_u32_vm(sc, pc), regs, &path, &appid);
    }
    const char *failure =
        reading_result(&path, &out->path_offset, "stub path load not found", "stub path load is ambiguous");
    if (failure) return failure;
    return reading_result(&appid, &out->appid_offset, "stub app id load not found", "stub app id load is ambiguous");
}

/* The job runs the stub as its threaded step: it takes the stub's address before it names the step. */
static bool job_runs_stub(const MachoImage *sc, uint64_t job_xref, uint32_t job_scan_window, uint64_t stub) {
    uint64_t window_start = job_xref > sc->text_vmaddr + job_scan_window ? job_xref - job_scan_window : sc->text_vmaddr;
    return macho_image_refers_to(sc, window_start, job_xref, stub);
}

/* Whether a `bl` follows the instruction at pc closely enough to be its call; sets its target. */
static bool call_follows(const MachoImage *sc, uint64_t pc, uint64_t *target) {
    for (unsigned k = 1; k <= GUID_CALL_LOOKAHEAD; k++) {
        uint64_t bl_pc = pc + k * ARM64_INSN_BYTES;
        if (macho_decode_bl(macho_read_u32_vm(sc, bl_pc), bl_pc, target)) return true;
    }
    return false;
}

/* The job converts its three GUIDs to text: `add x0, <callee-saved>, #offset` and a call, three times, to one function
 * and over three consecutive 16-byte fields. */
static const char *read_guid_offsets(const MachoImage *sc, uint64_t from, uint64_t to, uint32_t offsets[GUID_COUNT]) {
    size_t count = 0;
    uint64_t callee = 0;
    for (uint64_t pc = from; pc < to && pc + ARM64_INSN_BYTES <= text_end(sc); pc += ARM64_INSN_BYTES) {
        uint8_t rd = 0, rn = 0;
        uint32_t imm = 0;
        if (!macho_decode_add_imm(macho_read_u32_vm(sc, pc), &rd, &rn, &imm) || rd != 0 || !is_callee_saved(rn)) {
            continue;
        }
        uint64_t target = 0;
        if (!call_follows(sc, pc, &target)) return "job GUID address is not passed to a call";
        if (count == 0) callee = target;
        if (count < GUID_COUNT) offsets[count] = imm;
        if (target != callee) return "job GUID conversions call different functions";
        count++;
    }
    if (count != GUID_COUNT) return "job does not convert exactly three GUIDs";
    if (offsets[1] != offsets[0] + GUID_BYTES || offsets[2] != offsets[1] + GUID_BYTES) {
        return "job GUID offsets are not 16 bytes apart";
    }
    return NULL;
}

/* The offsets stored with `mov wR, #value` and `str wR, [xN, #offset]` in [from, to); the count may exceed cap. */
static size_t constant_store_offsets(const MachoImage *sc, uint64_t from, uint64_t to, uint32_t value,
                                     uint32_t offsets[CTOR_STORE_CAP]) {
    size_t count = 0;
    for (uint64_t pc = from; pc < to && pc + 2 * ARM64_INSN_BYTES <= text_end(sc); pc += ARM64_INSN_BYTES) {
        uint8_t mov_rd = 0, str_rt = 0;
        uint32_t offset = 0;
        uint64_t imm = 0;
        if (macho_decode_mov_wide(macho_read_u32_vm(sc, pc), &mov_rd, &imm) && imm == value &&
            macho_decode_str_w_imm(macho_read_u32_vm(sc, pc + ARM64_INSN_BYTES), &str_rt, NULL, &offset) &&
            str_rt == mov_rd) {
            if (count < CTOR_STORE_CAP) offsets[count] = offset;
            count++;
        }
    }
    return count;
}

/* The constructor sets the download flags with the native constant on one path and the compatibility-tool constant on
 * the other; the field is the offset both are stored at. */
static const char *read_flags_offset(const MachoImage *sc, uint64_t from, uint64_t to, const CegExtractAnchor *anchor,
                                     uint32_t *out) {
    uint32_t native[CTOR_STORE_CAP], compat[CTOR_STORE_CAP];
    size_t native_count = constant_store_offsets(sc, from, to, anchor->native_flags, native);
    size_t compat_count = constant_store_offsets(sc, from, to, anchor->compat_flags, compat);
    const char *none = "constructor flag store not found";
    if (native_count > CTOR_STORE_CAP || compat_count > CTOR_STORE_CAP) return "constructor flag store is ambiguous";

    Reading flags = {0};
    for (size_t i = 0; i < native_count; i++) {
        for (size_t j = 0; j < compat_count; j++) {
            if (native[i] == compat[j]) reading_add(&flags, native[i]);
        }
    }
    return reading_result(&flags, out, none, "constructor flag store is ambiguous");
}

static bool fits_in_job(uint32_t offset, uint64_t size) {
    return (uint64_t)offset + size <= ANCHOR_MAX_STRUCT_OFFSET;
}

/* The CEG hook reads the path and app id and writes the GUIDs and the flags at these offsets of Steam's job object. */
static bool job_offsets_in_range(const CegExtractLoc *loc) {
    return fits_in_job(loc->path_offset, sizeof(void *)) && fits_in_job(loc->appid_offset, sizeof(uint32_t)) &&
           fits_in_job(loc->guid_drm_offset, GUID_BYTES) && fits_in_job(loc->guid_split_offset, GUID_BYTES) &&
           fits_in_job(loc->guid_merge_offset, GUID_BYTES) && fits_in_job(loc->flags_offset, sizeof(uint32_t));
}

static const char *locate_job(const MachoImage *sc, const CegExtractAnchor *anchor, uint64_t stub, CegExtractLoc *out) {
    uint64_t job_str = macho_image_find_string(sc, anchor->job_string);
    uint64_t job_xref = 0;
    if (!job_str || macho_find_address_xrefs(sc->text, sc->text_size, sc->text_vmaddr, job_str, &job_xref, 1) == 0) {
        return "job anchor not found";
    }
    if (!job_runs_stub(sc, job_xref, anchor->job_scan_window, stub)) return "job does not run the stub";
    uint32_t guids[GUID_COUNT] = {0};
    const char *failure = read_guid_offsets(sc, job_xref, job_xref + anchor->job_scan_window, guids);
    if (failure) return failure;
    out->guid_drm_offset = guids[0];
    out->guid_split_offset = guids[1];
    out->guid_merge_offset = guids[2];
    return NULL;
}

static const char *locate_constructor(const MachoImage *sc, const CegExtractAnchor *anchor, CegExtractLoc *out) {
    uint64_t ctor_str = macho_image_find_string(sc, anchor->ctor_string);
    uint64_t ctor_xref = 0;
    if (!ctor_str || macho_find_address_xrefs(sc->text, sc->text_size, sc->text_vmaddr, ctor_str, &ctor_xref, 1) == 0) {
        return "constructor anchor not found";
    }
    return read_flags_offset(sc, ctor_xref, ctor_xref + anchor->ctor_scan_window, anchor, &out->flags_offset);
}

/* The stub is the function that logs the failure line; the job proves it is the right one by running it as its
 * threaded GUID-extraction step (it takes the stub's address next to the step's name). The job fields come from the
 * stub (path, app id), the job (GUIDs) and its constructor (flags). */
const char *steamclient_locate_ceg_extract(const MachoImage *sc, const CegExtractAnchor *anchor, CegExtractLoc *out) {
    memset(out, 0, sizeof(*out));

    uint64_t stub = macho_image_find_func_by_string(sc, anchor->stub_string, anchor->stub_scan_back, NULL);
    if (!stub) return "stub anchor not found";
    const char *failure = read_stub_fields(sc, stub, stub + anchor->stub_scan_window, out);
    if (!failure) failure = locate_job(sc, anchor, stub, out);
    if (!failure) failure = locate_constructor(sc, anchor, out);
    if (failure) return failure;
    if (!job_offsets_in_range(out)) return "job offset out of range";
    out->stub_vm = stub;
    return NULL;
}

enum {
    APP_LOOKUP_CALLS = 2,
    BUILD_XREF_CAP = 16,
    TRACKING_XREF_CAP = 4, /* a function names itself a few times in its logs */
    CALLER_CAP = 64,
    STRAIGHT_CHECK_CAP = 3 * CALLER_CAP + 1, /* the platform check's callers, two per build check caller, the lookup */
    PATH_SCAN_MAX = 1024,                    /* the instructions a scan that follows every path keeps one entry for */
    PLATFORM_ARG_HOST = 1,                   /* the third argument of the platform check: judge the app's macOS build */
    PLATFORM_ARG_REG = 2,
    BUILD_ARG_OS_TYPE_REG = 1,
};

/* The addresses of the strings of a list (anchor_db keeps each list non-empty); false when one is not in the image. */
static bool find_strings(const MachoImage *sc, const char (*strings)[ANCHOR_STR_MAX], size_t count, uint64_t *out) {
    for (size_t i = 0; i < count; i++) {
        out[i] = macho_image_find_string(sc, strings[i]);
        if (!out[i]) return false;
    }
    return true;
}

/* Whether [from, from + window) takes the address of every one of the strings at strs. */
static bool refers_to_all(const MachoImage *sc, uint64_t from, uint32_t window, const uint64_t *strs, size_t count) {
    for (size_t i = 0; i < count; i++) {
        if (!macho_image_refers_to(sc, from, from + window, strs[i])) return false;
    }
    return true;
}

/* The invalid-platform tracking functions, each found by the name it logs: [start, end), end being the next function's
 * start or the anchor's window, whichever comes first. */
typedef struct {
    uint64_t start[NATIVE_BUILD_STRINGS_MAX];
    uint64_t end[NATIVE_BUILD_STRINGS_MAX];
    size_t count;
} TrackingFunctions;

/* The function that names each tracking string: every reference to it lies in the same function. */
static const char *find_tracking(const MachoImage *sc, const NativeBuildCheckAnchor *anchor, const MachoRefQuery *xrefs,
                                 TrackingFunctions *out) {
    out->count = anchor->tracking_string_count;
    for (size_t i = 0; i < out->count; i++) {
        out->start[i] = 0;
        if (xrefs[i].count == xrefs[i].cap) return "tracking string has too many references";
        for (size_t r = 0; r < xrefs[i].count; r++) {
            uint64_t fn = macho_find_prologue_back(sc->text, sc->text_size, sc->text_vmaddr, xrefs[i].pcs[r],
                                                   anchor->tracking_scan_back);
            if (!fn) return "tracking string is referenced outside a function";
            if (out->start[i] && fn != out->start[i]) return "tracking anchor is ambiguous";
            out->start[i] = fn;
        }
        if (!out->start[i]) return "tracking anchor not found";
        out->end[i] = macho_image_next_function(sc, out->start[i], out->start[i] + anchor->tracking_scan_window);
    }
    return NULL;
}

static bool in_tracking(const TrackingFunctions *t, uint64_t pc) {
    for (size_t i = 0; i < t->count; i++) {
        if (pc >= t->start[i] && pc < t->end[i]) return true;
    }
    return false;
}

/* The platform check is the one function the tracking functions call that reads every platform string. */
static const char *find_platform_check(const MachoImage *sc, const NativeBuildCheckAnchor *anchor,
                                       const TrackingFunctions *t, const uint64_t *strs, uint64_t *out) {
    uint64_t found = 0;
    for (size_t i = 0; i < t->count; i++) {
        for (uint64_t pc = t->start[i]; pc < t->end[i]; pc += ARM64_INSN_BYTES) {
            uint64_t target = 0;
            if (!macho_decode_bl(macho_read_u32_vm(sc, pc), pc, &target) || target == found ||
                !refers_to_all(sc, target, anchor->platform_scan_window, strs, anchor->platform_string_count)) {
                continue;
            }
            if (found) return "platform check is ambiguous";
            found = target;
        }
    }
    if (!found) return "platform check not found";
    *out = found;
    return NULL;
}

/* The stretches of code each value the locator reads must be reached through straight, with the failure each one
 * means; checked together in one pass at the end. The caller caps keep their number within the capacity. */
typedef struct {
    MachoStraightRange ranges[STRAIGHT_CHECK_CAP];
    const char *failure[STRAIGHT_CHECK_CAP];
    size_t count;
} StraightChecks;

_Static_assert(STRAIGHT_CHECK_CAP == CALLER_CAP + 2 * CALLER_CAP + 1,
               "one stretch per platform check caller, two per build check caller and one for the app lookup");

static void require_straight(StraightChecks *checks, uint64_t from, uint64_t to, const char *failure) {
    checks->ranges[checks->count] = (MachoStraightRange){.from = from, .to = to};
    checks->failure[checks->count++] = failure;
}

static const char *check_straight(const MachoImage *sc, StraightChecks *checks) {
    macho_image_find_jumps_in(sc, checks->ranges, checks->count);
    for (size_t i = 0; i < checks->count; i++) {
        if (checks->ranges[i].jumped_into) return checks->failure[i];
    }
    return NULL;
}

/* The hook changes the platform check's answer to the macOS-build question only, so Steam must ask it, and only from
 * the tracking functions. Every caller passes a constant question. */
static const char *check_platform_questions(const MachoImage *sc, const NativeBuildCheckAnchor *anchor,
                                            const TrackingFunctions *t, const MachoCallQuery *callers,
                                            StraightChecks *checks) {
    if (callers->count == callers->cap) return "platform check has too many callers";
    if (callers->address_taken) return "platform check is called through a pointer";
    const uint64_t *calls = callers->pcs;
    bool host = false;
    for (size_t i = 0; i < callers->count; i++) {
        uint64_t question = 0, set_at = 0;
        if (!arm64_constant_before(sc, calls[i], anchor->platform_caller_scan_back, PLATFORM_ARG_REG, &question,
                                   &set_at) ||
            question > PLATFORM_ARG_HOST) {
            return "platform check question not read";
        }
        require_straight(checks, set_at, calls[i], "platform check question not read");
        if (question == PLATFORM_ARG_HOST && !in_tracking(t, calls[i])) {
            return "platform check judges the macOS build outside the tracking";
        }
        host |= question == PLATFORM_ARG_HOST;
    }
    if (!host) return "platform check is never asked about the macOS build";
    return NULL;
}

/* What the app lookup scan knows each register holds: the app id the platform check was called with, a pointer
 * loaded from a global slot (a candidate app cache), or the app list (such a pointer plus a constant offset); slot is
 * the global slot the pointer of a cache or list register came from. */
typedef struct {
    uint32_t app_id;
    uint32_t cache;
    uint32_t list;
    uint64_t slot[ARM64_REG_SP];
} LookupRegisters;

static void lookup_step(LookupRegisters *l, const Arm64Values *regs, uint32_t insn, Reading *list_offset) {
    uint8_t rd = 0, rn = 0, rm = 0;
    uint32_t imm = 0;
    uint32_t app_id = 0, cache = 0, list = 0; /* what rd holds after the instruction */
    uint64_t slot = 0;
    if (macho_decode_ldr_x_imm(insn, &rd, &rn, &imm) && arm64_holds_address(regs, rn)) {
        slot = regs->value[rn] + imm;
        cache = macho_gpr_bit(rd);
    } else if (macho_decode_add_reg(insn, &rd, &rn, &rm) &&
               (((l->cache & macho_gpr_bit(rn)) && arm64_holds_constant(regs, rm)) ||
                ((l->cache & macho_gpr_bit(rm)) && arm64_holds_constant(regs, rn)))) {
        uint8_t cache_reg = l->cache & macho_gpr_bit(rn) && arm64_holds_constant(regs, rm) ? rn : rm;
        uint8_t offset_reg = cache_reg == rn ? rm : rn;
        reading_add(list_offset, (uint32_t)regs->value[offset_reg]);
        slot = l->slot[cache_reg];
        list = macho_gpr_bit(rd);
    } else if (macho_decode_add_imm(insn, &rd, &rn, &imm) && (l->cache & macho_gpr_bit(rn))) {
        reading_add(list_offset, imm);
        slot = l->slot[rn];
        list = macho_gpr_bit(rd);
    } else if (macho_decode_mov_reg(insn, &rd, &rm)) {
        app_id = l->app_id & macho_gpr_bit(rm) ? macho_gpr_bit(rd) : 0;
        cache = l->cache & macho_gpr_bit(rm) ? macho_gpr_bit(rd) : 0;
        list = l->list & macho_gpr_bit(rm) ? macho_gpr_bit(rd) : 0;
        if (rm < ARM64_REG_SP) slot = l->slot[rm];
    } else if (macho_decode_mov_wreg(insn, &rd, &rm)) { /* 32 bits: the app id fits, a pointer does not */
        app_id = l->app_id & macho_gpr_bit(rm) ? macho_gpr_bit(rd) : 0;
    }
    uint32_t forgotten = macho_insn_forgotten_gprs(insn);
    l->app_id = (l->app_id & ~forgotten) | app_id;
    l->cache = (l->cache & ~forgotten) | cache;
    l->list = (l->list & ~forgotten) | list;
    if ((cache | list) && rd < ARM64_REG_SP) l->slot[rd] = slot;
}

/* What the app lookup scan knows at one point of the code. */
typedef struct {
    Arm64Values values;
    LookupRegisters lookup;
} LookupState;

/* What two paths that meet both know. */
static void lookup_join(LookupState *into, const LookupState *other) {
    arm64_values_join(&into->values, &other->values);
    uint32_t same_slot = 0;
    for (unsigned r = 0; r < ARM64_REG_SP; r++) {
        if (into->lookup.slot[r] == other->lookup.slot[r]) same_slot |= macho_gpr_bit((uint8_t)r);
    }
    into->lookup.app_id &= other->lookup.app_id;
    into->lookup.cache &= other->lookup.cache & same_slot;
    into->lookup.list &= other->lookup.list & same_slot;
}

/* The paths of a forward scan from one entry: the state at the instruction it reaches, and the branches ahead. */
typedef struct {
    LookupState state;
    LookupState branched; /* what the paths still to join know: every pending branch's state, joined */
    bool targets[PATH_SCAN_MAX + 1];
    size_t pending; /* targets ahead that a branch jumps to */
    bool falls_through;
} LookupPaths;

/* Joins the branches that land on instruction at; false when no path reaches it. */
static bool lookup_paths_reach(LookupPaths *p, size_t at) {
    if (p->targets[at]) {
        if (p->falls_through) {
            lookup_join(&p->state, &p->branched);
        } else {
            p->state = p->branched;
        }
        p->falls_through = true;
        p->targets[at] = false;
        p->pending--;
    }
    return p->falls_through;
}

/* A forward branch to instruction to, taken with the current state. */
static void lookup_paths_branch(LookupPaths *p, size_t to) {
    if (p->pending == 0) {
        p->branched = p->state;
    } else {
        lookup_join(&p->branched, &p->state);
    }
    if (!p->targets[to]) p->pending++;
    p->targets[to] = true;
}

/* The app lookup the platform check starts with: two calls with x0 = the app list, a pointer loaded from a global slot
 * plus a constant offset (by `add` or a copy): the wait for the app cache, then find, which also takes the app id the
 * check was called with in w1. Both calls take the list from the same slot, which is the app cache's. Forward
 * branches before find (a profiler scope, say) are followed, each target knowing only what every path into it
 * knows; one that goes back, or that skips either call, fails the read. */
static const char *read_app_lookup(const MachoImage *sc, uint64_t func_vm, uint32_t window, NativeBuildCheckLoc *out,
                                   StraightChecks *checks) {
    if (window / ARM64_INSN_BYTES > PATH_SCAN_MAX) return "platform scan window is too large";
    uint64_t limit = func_vm + window;
    if (limit > text_end(sc)) limit = text_end(sc);
    LookupPaths paths = {.state = {.lookup = {.app_id = macho_gpr_bit(1)}}, .falls_through = true};
    LookupState *state = &paths.state;
    Reading list_offset = {0};
    uint64_t callees[APP_LOOKUP_CALLS] = {0}, slots[APP_LOOKUP_CALLS] = {0}, find_pc = 0;
    size_t call_count = 0;
    bool loads_a_slot = false, find_takes_app_id = false;

    for (uint64_t pc = func_vm; pc < limit && call_count < APP_LOOKUP_CALLS; pc += ARM64_INSN_BYTES) {
        if (!lookup_paths_reach(&paths, (size_t)((pc - func_vm) / ARM64_INSN_BYTES))) continue;
        uint32_t insn = macho_read_u32_vm(sc, pc);
        uint64_t target = 0;
        if (macho_decode_direct_branch(insn, pc, &target)) {
            if (target <= pc || target >= limit) return "app lookup not read";
            lookup_paths_branch(&paths, (size_t)((target - func_vm) / ARM64_INSN_BYTES));
        }
        if (macho_decode_bl(insn, pc, &target) && (state->lookup.list & macho_gpr_bit(0))) {
            if (paths.pending) return "app lookup not read"; /* a path jumps over this call */
            if (call_count == APP_LOOKUP_CALLS - 1) find_takes_app_id = (state->lookup.app_id & macho_gpr_bit(1)) != 0;
            slots[call_count] = state->lookup.slot[0];
            callees[call_count++] = target;
            find_pc = pc;
        }
        lookup_step(&state->lookup, &state->values, insn, &list_offset);
        loads_a_slot |= state->lookup.cache != 0;
        arm64_values_step(&state->values, insn, pc);
        paths.falls_through = !macho_insn_leaves_straight_line(insn);
    }
    if (!loads_a_slot) return "app cache load not found";
    if (call_count < APP_LOOKUP_CALLS) return "app lookup calls not found";
    if (slots[0] != slots[1]) return "app cache slot is ambiguous";
    if (!find_takes_app_id) return "app lookup does not pass the app id";
    /* x0 held the list at both calls, and only an add with a read offset makes a list. */
    if (list_offset.distinct > 1) return "app list offset is ambiguous";
    require_straight(checks, func_vm, find_pc, "app lookup not read");
    out->app_list_offset = list_offset.value;
    out->app_cache_slot_vm = slots[0];
    out->app_cache_wait_vm = callees[0];
    out->app_list_find_vm = callees[1];
    return NULL;
}

/* The build check is the one function that names every build string. A function that names them all names the first,
 * so the references to the first are the candidates. */
static const char *find_build_check(const MachoImage *sc, const NativeBuildCheckAnchor *anchor, const uint64_t *strs,
                                    const MachoRefQuery *first_string, uint64_t *out) {
    if (first_string->count == first_string->cap) return "build string has too many references";
    uint64_t found = 0;
    for (size_t i = 0; i < first_string->count; i++) {
        uint64_t fn = macho_find_prologue_back(sc->text, sc->text_size, sc->text_vmaddr, first_string->pcs[i],
                                               anchor->build_scan_back);
        if (!fn || fn == found || !refers_to_all(sc, fn, anchor->build_scan_window, strs, anchor->build_string_count)) {
            continue;
        }
        if (found) return "build check is ambiguous";
        found = fn;
    }
    if (!found) return "build check not found";
    *out = found;
    return NULL;
}

/* The pc of the call to find_vm whose result the call at call_pc gets in x0 on every path from it: kept in other
 * registers by `mov`, in no register a later write or call took, with the forward branches inside the stretch joining
 * what each path keeps (an if/else included); 0 when there is none. A branch back between the two calls (a loop)
 * leaves nothing proven. That no path from outside jumps in is for the caller to require. */
static uint64_t found_app_call(const MachoImage *sc, uint64_t call_pc, uint32_t scan_back, uint64_t find_vm) {
    uint64_t from = call_pc > sc->text_vmaddr + scan_back ? call_pc - scan_back : sc->text_vmaddr;
    size_t length = (size_t)((call_pc - from) / ARM64_INSN_BYTES);
    if (length > PATH_SCAN_MAX) return 0; /* the caller rejects a longer window; this only keeps the arrays safe */
    uint32_t joined[PATH_SCAN_MAX + 1];   /* at each instruction, what every branch into it keeps */
    bool entered[PATH_SCAN_MAX + 1];      /* whether a branch from after the find call jumps there */
    memset(entered, 0, sizeof(entered));
    uint32_t app_regs = 0; /* the registers that hold the app on the path that falls through */
    bool falls_through = true;
    uint64_t find_pc = 0;
    for (size_t k = 0; k <= length; k++) {
        if (entered[k]) {
            app_regs = falls_through ? app_regs & joined[k] : joined[k];
            falls_through = true;
        }
        if (k == length) break;
        uint64_t pc = from + k * ARM64_INSN_BYTES, target = 0;
        uint32_t insn = macho_read_u32_vm(sc, pc);
        bool calls_find = macho_decode_bl(insn, pc, &target) && target == find_vm;
        if (!falls_through && !calls_find) continue; /* reached by no path from the find call */
        uint8_t rd = 0, rm = 0;
        bool copies_app = macho_decode_mov_reg(insn, &rd, &rm) && (app_regs & macho_gpr_bit(rm));
        if (find_pc && macho_decode_direct_branch(insn, pc, &target) && target > from && target <= call_pc) {
            if (target <= pc) { /* a loop: no path from that find call is followed, only from a later one */
                find_pc = 0;
                app_regs = 0;
                falls_through = true;
                memset(entered + k + 1, 0, (length - k) * sizeof(bool));
                continue;
            }
            size_t at = (size_t)((target - from) / ARM64_INSN_BYTES);
            joined[at] = entered[at] ? joined[at] & app_regs : app_regs;
            entered[at] = true;
        }
        app_regs &= ~macho_insn_written_gprs(insn);
        if (find_pc) falls_through = !macho_insn_leaves_straight_line(insn);
        if (calls_find) { /* a path from this call starts here */
            app_regs = macho_gpr_bit(0);
            falls_through = true;
            find_pc = pc;
            memset(entered + k + 1, 0, (length - k) * sizeof(bool)); /* the paths that matter start here */
        }
        if (copies_app) app_regs |= macho_gpr_bit(rd);
    }
    return falls_through && (app_regs & macho_gpr_bit(0)) ? find_pc : 0;
}

/* Steam's guard before a build check call: `bl os_type` (the running OS type), `mov w1, #K`, `bl os_compat` with x0
 * still os_type's result, and a test of the bool it returns (`cbz w0` or `tbz w0, #0`) that jumps past the build
 * check call: the build check runs only when os_compat(os_type(), K) holds. */
typedef struct {
    uint64_t os_type_vm;
    uint64_t os_compat_vm;
    uint64_t start; /* the pc of the os_type call */
    uint32_t os_type;
} BuildGuard;

static bool read_build_guard(const MachoImage *sc, uint64_t call_pc, uint32_t scan_back, BuildGuard *out) {
    uint64_t from = call_pc > sc->text_vmaddr + scan_back ? call_pc - scan_back : sc->text_vmaddr;
    uint64_t cbz_pc = 0;
    for (uint64_t pc = call_pc; pc > from && !cbz_pc;) {
        pc -= ARM64_INSN_BYTES;
        uint32_t insn = macho_read_u32_vm(sc, pc), bit = 0;
        uint8_t rt = 0;
        uint64_t target = 0;
        bool w_reg = (insn >> 31) == 0; /* the bool is tested in w0, as a 32-bit register */
        bool tests_bool = ((macho_decode_cbz(insn, pc, &rt, &target) && w_reg) ||
                           (macho_decode_tbz(insn, pc, &rt, &bit, &target) && bit == 0)) &&
                          rt == 0;
        if (tests_bool && target > call_pc) cbz_pc = pc;
    }
    uint64_t compat_pc = cbz_pc - ARM64_INSN_BYTES, os_type_pc = 0;
    if (!cbz_pc || !macho_decode_bl(macho_read_u32_vm(sc, compat_pc), compat_pc, &out->os_compat_vm)) return false;
    for (uint64_t pc = compat_pc; pc > from && !os_type_pc;) {
        pc -= ARM64_INSN_BYTES;
        uint32_t insn = macho_read_u32_vm(sc, pc);
        if (macho_decode_bl(insn, pc, &out->os_type_vm)) {
            os_type_pc = pc;
        } else if (macho_insn_forgotten_gprs(insn) & macho_gpr_bit(0)) {
            return false; /* x0 is no longer the OS type at the comparison */
        }
    }
    uint64_t os_type = 0;
    if (!os_type_pc || !arm64_constant_before(sc, compat_pc, (uint32_t)(compat_pc - os_type_pc), BUILD_ARG_OS_TYPE_REG,
                                              &os_type, NULL)) {
        return false;
    }
    out->start = os_type_pc;
    out->os_type = (uint32_t)os_type;
    return true;
}

/* Steam's callers of the build check that give it the app the lookup found, so the two agree on what an app is: each
 * guards the call with Steam's OS type comparison and passes the build check the same constant OS type, and the call
 * is reached only straight from the find call and from the guard. The hook asks the same question with the same
 * functions. */
static const char *read_build_callers(const MachoImage *sc, const NativeBuildCheckAnchor *anchor,
                                      const MachoCallQuery *callers, NativeBuildCheckLoc *loc, StraightChecks *checks) {
    if (callers->count == callers->cap) return "build check has too many callers";
    if (callers->address_taken) return "build check is called through a pointer";
    if (anchor->build_caller_scan_back / ARM64_INSN_BYTES > PATH_SCAN_MAX) {
        return "build caller scan window is too large";
    }
    const uint64_t *calls = callers->pcs;
    bool takes_found_app = false;
    for (size_t i = 0; i < callers->count; i++) {
        uint64_t find_pc = found_app_call(sc, calls[i], anchor->build_caller_scan_back, loc->app_list_find_vm);
        if (!find_pc) continue;
        takes_found_app = true;
        BuildGuard guard = {0};
        uint64_t os_type = 0;
        if (!read_build_guard(sc, calls[i], anchor->build_caller_scan_back, &guard)) {
            return "build check guard not found";
        }
        if (!arm64_constant_before(sc, calls[i], (uint32_t)(calls[i] - guard.start), BUILD_ARG_OS_TYPE_REG, &os_type,
                                   NULL) ||
            (uint32_t)os_type != guard.os_type) {
            return "build check OS type not read";
        }
        require_straight(checks, find_pc, calls[i], "build check never takes a found app");
        require_straight(checks, guard.start, calls[i], "build check guard not found");
        if (loc->os_type_vm && (loc->os_type_vm != guard.os_type_vm || loc->os_compat_vm != guard.os_compat_vm ||
                                (uint32_t)loc->build_os_type != guard.os_type)) {
            return "build check guard is ambiguous";
        }
        loc->os_type_vm = guard.os_type_vm;
        loc->os_compat_vm = guard.os_compat_vm;
        loc->build_os_type = (int32_t)guard.os_type;
    }
    return takes_found_app ? NULL : "build check never takes a found app";
}

static const char *locate_native_build_check(const MachoImage *sc, const NativeBuildCheckAnchor *anchor,
                                             NativeBuildCheckLoc *out) {
    uint64_t platform_strs[NATIVE_BUILD_STRINGS_MAX], build_strs[NATIVE_BUILD_STRINGS_MAX];
    if (!find_strings(sc, anchor->platform_strings, anchor->platform_string_count, platform_strs)) {
        return "platform string not found";
    }
    if (!find_strings(sc, anchor->build_strings, anchor->build_string_count, build_strs)) {
        return "build string not found";
    }
    uint64_t tracking_strs[NATIVE_BUILD_STRINGS_MAX];
    if (!find_strings(sc, anchor->tracking_strings, anchor->tracking_string_count, tracking_strs)) {
        return "tracking string not found";
    }
    /* One pass for the references the whole text holds: the first to each tracking string, all to a build string. */
    uint64_t tracking_xrefs[NATIVE_BUILD_STRINGS_MAX][TRACKING_XREF_CAP + 1], build_xrefs[BUILD_XREF_CAP + 1];
    MachoRefQuery xrefs[NATIVE_BUILD_STRINGS_MAX + 1];
    size_t tracking_count = anchor->tracking_string_count;
    for (size_t i = 0; i < tracking_count; i++) {
        xrefs[i] = (MachoRefQuery){.target = tracking_strs[i], .pcs = tracking_xrefs[i], .cap = TRACKING_XREF_CAP + 1};
    }
    xrefs[tracking_count] = (MachoRefQuery){.target = build_strs[0], .pcs = build_xrefs, .cap = BUILD_XREF_CAP + 1};
    macho_image_find_xrefs(sc, xrefs, tracking_count + 1);

    TrackingFunctions tracking;
    const char *tracking_failure = find_tracking(sc, anchor, xrefs, &tracking);
    if (tracking_failure) return tracking_failure;
    StraightChecks checks = {.count = 0};
    const char *failure = find_platform_check(sc, anchor, &tracking, platform_strs, &out->platform_check_vm);
    if (!failure) failure = read_app_lookup(sc, out->platform_check_vm, anchor->platform_scan_window, out, &checks);
    if (!failure) failure = find_build_check(sc, anchor, build_strs, &xrefs[tracking_count], &out->build_check_vm);
    if (failure) return failure;

    /* One pass for the callers of both checks. */
    uint64_t platform_calls[CALLER_CAP + 1], build_calls[CALLER_CAP + 1];
    MachoCallQuery callers[] = {
        {.target = out->platform_check_vm, .pcs = platform_calls, .cap = CALLER_CAP + 1},
        {.target = out->build_check_vm, .pcs = build_calls, .cap = CALLER_CAP + 1},
    };
    macho_image_find_calls(sc, callers, 2);
    failure = check_platform_questions(sc, anchor, &tracking, &callers[0], &checks);
    if (!failure) failure = read_build_callers(sc, anchor, &callers[1], out, &checks);
    if (!failure) failure = check_straight(sc, &checks);
    return failure;
}

/* The platform check is found from the invalid-platform tracking that calls it, its app lookup from its own first
 * instructions, and the build check from the OS values it names and from Steam's caller that gives it a found app,
 * the OS type to judge and the guard that compares that OS type with the running one. */
const char *steamclient_locate_native_build_check(const MachoImage *sc, const NativeBuildCheckAnchor *anchor,
                                                  NativeBuildCheckLoc *out) {
    memset(out, 0, sizeof(*out));
    const char *failure = locate_native_build_check(sc, anchor, out);
    if (failure) memset(out, 0, sizeof(*out));
    return failure;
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
    ctx->native_build_check.failure =
        steamclient_locate_native_build_check(sc, &db->native_build_check, &ctx->native_build_check);
}
