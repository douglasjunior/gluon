#include "locator/steamservice_locate.h"

#include <string.h>

enum { ARM64_FP = 29 };

typedef bool (*LoadDecoder)(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset);

static bool loads_frame_offset(const MachoImage *img, uint64_t from, uint64_t to, LoadDecoder decode, uint32_t off) {
    uint64_t text_end = img->text_vmaddr + img->text_size;
    for (uint64_t pc = from; pc < to && pc + ARM64_INSN_BYTES <= text_end; pc += ARM64_INSN_BYTES) {
        uint8_t rn = 0;
        uint32_t found = 0;
        if (decode(macho_read_u32_vm(img, pc), NULL, &rn, &found) && rn == ARM64_FP && found == off) return true;
    }
    return false;
}

/* `bl getter`, then `ldr xA, [x0]` and `ldr xB, [xA, #slot]`: Steam's allocator and the slot it calls. */
static uint64_t find_allocator_call(const MachoImage *img, uint64_t from, uint64_t to, uint32_t slot) {
    uint64_t text_end = img->text_vmaddr + img->text_size;
    for (uint64_t pc = from; pc < to && pc + 3 * ARM64_INSN_BYTES <= text_end; pc += ARM64_INSN_BYTES) {
        uint64_t getter = 0;
        if (!macho_decode_bl(macho_read_u32_vm(img, pc), pc, &getter)) continue;
        uint8_t vt_reg = 0, vt_base = 0, fn_base = 0;
        uint32_t vt_off = 0, fn_off = 0;
        if (macho_decode_ldr_x_imm(macho_read_u32_vm(img, pc + ARM64_INSN_BYTES), &vt_reg, &vt_base, &vt_off) &&
            vt_base == 0 && vt_off == 0 &&
            macho_decode_ldr_x_imm(macho_read_u32_vm(img, pc + 2 * ARM64_INSN_BYTES), NULL, &fn_base, &fn_off) &&
            fn_base == vt_reg && fn_off == slot) {
            return getter;
        }
    }
    return 0;
}

static bool has_cmp_w0(const MachoImage *img, uint64_t from, uint64_t to, uint32_t value) {
    uint64_t text_end = img->text_vmaddr + img->text_size;
    for (uint64_t pc = from; pc < to && pc + ARM64_INSN_BYTES <= text_end; pc += ARM64_INSN_BYTES) {
        uint8_t rn = 0;
        uint32_t imm = 0;
        if (macho_decode_cmp_w_imm(macho_read_u32_vm(img, pc), &rn, &imm) && rn == 0 && imm == value) return true;
    }
    return false;
}

static bool has_mov_w(const MachoImage *img, uint64_t from, uint64_t to, uint32_t value) {
    uint64_t text_end = img->text_vmaddr + img->text_size;
    for (uint64_t pc = from; pc < to && pc + ARM64_INSN_BYTES <= text_end; pc += ARM64_INSN_BYTES) {
        uint32_t imm = 0;
        if (macho_decode_mov_imm16(macho_read_u32_vm(img, pc), NULL, &imm) && imm == value) return true;
    }
    return false;
}

/* The function right after the getter that returns the work item's name, confirmed by reading the flags, testing the
 * compatibility-tool bit and calling CallFunction. */
static uint64_t find_thread_process(const MachoImage *img, const CegServicecallAnchor *anchor, uint64_t call) {
    uint64_t name = macho_image_find_string(img, anchor->work_item_string);
    uint64_t xref = 0;
    if (!name || macho_find_adrp_add_xrefs(img->text, img->text_size, img->text_vmaddr, name, &xref, 1) == 0) return 0;
    uint64_t text_end = img->text_vmaddr + img->text_size;
    uint64_t work = xref + ARM64_INSN_BYTES;
    if (work + ARM64_INSN_BYTES > text_end || !macho_is_ret(macho_read_u32_vm(img, work))) return 0;
    work += ARM64_INSN_BYTES;
    bool reads_flags = false, tests_bit = false, calls = false;
    for (uint64_t pc = work; pc < work + anchor->work_scan_window && pc + ARM64_INSN_BYTES <= text_end;
         pc += ARM64_INSN_BYTES) {
        uint32_t insn = macho_read_u32_vm(img, pc);
        uint8_t rn = 0;
        uint32_t value = 0;
        uint64_t target = 0;
        if (macho_decode_ldr_w_imm(insn, NULL, &rn, &value) && rn == 0 && value == anchor->work_flags_offset) {
            reads_flags = true;
        } else if (macho_decode_tbnz(insn, NULL, &value) && value == anchor->compat_call_bit) {
            tests_bit = true;
        } else if (macho_decode_bl(insn, pc, &target) && target == call) {
            calls = true;
        }
    }
    return reads_flags && tests_bit && calls ? work : 0;
}

const char *steamservice_locate_ceg_servicecall(const MachoImage *svc, const CegServicecallAnchor *anchor,
                                                CegServicecallLoc *out) {
    memset(out, 0, sizeof(*out));
    uint64_t add = macho_image_find_func_by_string(svc, anchor->add_string, anchor->add_scan_back, NULL);
    if (!add) return "AddModule anchor not found";
    uint64_t call = macho_image_find_func_by_string(svc, anchor->call_string, anchor->call_scan_back, NULL);
    if (!call) return "CallFunction anchor not found";

    uint64_t end = call + anchor->call_scan_window;
    if (!loads_frame_offset(svc, call, end, macho_decode_ldr_w_imm, anchor->in_size_arg_offset) ||
        !loads_frame_offset(svc, call, end, macho_decode_ldr_x_imm, anchor->out_arg_offset) ||
        !loads_frame_offset(svc, call, end, macho_decode_ldr_x_imm, anchor->out_size_arg_offset)) {
        return "CallFunction does not read its stack arguments";
    }
    uint64_t allocator = find_allocator_call(svc, call, end, anchor->alloc_slot_offset);
    if (!allocator) return "CallFunction does not allocate through the allocator slot";
    /* The result checks follow the call into the module, later in the function. */
    uint64_t result_end = call + 2 * anchor->call_scan_window;
    if (!has_cmp_w0(svc, call, result_end, anchor->result_ok) ||
        !has_mov_w(svc, call, result_end, anchor->result_too_large)) {
        return "CallFunction does not use the result codes";
    }

    uint64_t work = find_thread_process(svc, anchor, call);
    if (!work) return "ThreadProcess does not route calls by the compatibility-tool bit";
    out->work_vm = work;
    out->add_vm = add;
    out->call_vm = call;
    out->allocator_vm = allocator;
    return NULL;
}
