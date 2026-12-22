#ifndef GLUON_MACHO_SCAN_H
#define GLUON_MACHO_SCAN_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum {
    ARM64_INSN_BYTES = 4,
    ARM64_CALLEE_SAVED_FIRST = 19,
    ARM64_CALLEE_SAVED_LAST = 28,
    ARM64_REG_SP = 31,
};

typedef struct {
    const uint8_t *text;
    size_t text_size;
    uint64_t text_vmaddr;
    const uint8_t *cstring;
    size_t cstring_size;
    uint64_t cstring_vmaddr;
    int64_t slide;
    /* LC_FUNCTION_STARTS: ULEB128 offsets of each function from the previous one, the first from image_vmaddr (the
     * __TEXT segment's address); NULL when the image has none. */
    const uint8_t *function_starts;
    size_t function_starts_size;
    uint64_t image_vmaddr;
} MachoImage;

/* Bit n stands for xn (n < 31) in a set of general-purpose registers; sp and xzr have none. */
static inline uint32_t macho_gpr_bit(uint32_t reg) {
    return reg < ARM64_REG_SP ? 1u << reg : 0;
}

/* Pure buffer-based ARM64 / Mach-O scanning helpers (no dyld dependency, unit-testable). */
uint32_t macho_read_u32_le(const uint8_t *p);
uint32_t macho_read_u32_vm(const MachoImage *img, uint64_t vmaddr);

uint64_t macho_find_cstring(const uint8_t *cstring, size_t cstring_size, uint64_t cstring_vmaddr, const char *needle);

/* The references to one address that a scan for adrp/add pairs (or adr) collects: up to cap pcs, in address order. */
typedef struct {
    uint64_t target;
    uint64_t *pcs;
    size_t cap;
    size_t count;
} MachoRefQuery;

/* Every query in one pass over the code, which stops once each has cap references. */
void macho_image_find_xrefs(const MachoImage *img, MachoRefQuery *queries, size_t query_count);
/* The pcs where code forms target_vmaddr (adrp/add, or adr), up to max_results, in address order. */
size_t macho_find_address_xrefs(const uint8_t *text, size_t text_size, uint64_t text_vmaddr, uint64_t target_vmaddr,
                                uint64_t *out_pcs, size_t max_results);
/* The general-purpose registers (bit n for xn, n < 31) an instruction may write, never fewer than it does: its
 * destination, what a load fills (signed, atomic and exclusive ones included) and a pre- or post-index writes back,
 * the fixed register of a HINT that writes one (pointer authentication, CHKFEAT), and x0..x18 and x30 for a call or
 * an exception-generating instruction (svc). */
uint32_t macho_insn_written_gprs(uint32_t insn);
/* What a forward scan of values must forget at insn: what it writes, or every register when it leaves the straight
 * line. */
uint32_t macho_insn_forgotten_gprs(uint32_t insn);
/* BR and its pointer-authenticating forms: a jump whose target the code does not show (a switch table, say). */
bool macho_insn_is_indirect_jump(uint32_t insn);
/* b, br, ret, brk and udf: the next instruction is reached, if at all, from somewhere else, so a forward scan of
 * values must forget them all. */
bool macho_insn_leaves_straight_line(uint32_t insn);
/* ADR Xd, <label>: the address it forms. */
bool macho_decode_adr(uint32_t insn, uint64_t pc, uint8_t *out_rd, uint64_t *out_target);
/* B, B.cond, CBZ/CBNZ and TBZ/TBNZ: where they jump. */
bool macho_decode_direct_branch(uint32_t insn, uint64_t pc, uint64_t *out_target);
/* CBZ Wt or Xt: the register it tests and where it jumps when it is zero. */
bool macho_decode_cbz(uint32_t insn, uint64_t pc, uint8_t *out_rt, uint64_t *out_target);
/* TBZ Wt or Xt: the register and bit it tests and where it jumps when the bit is zero. */
bool macho_decode_tbz(uint32_t insn, uint64_t pc, uint8_t *out_rt, uint32_t *out_bit, uint64_t *out_target);

/* A stretch of code that must be reached only straight from its first instruction. */
typedef struct {
    uint64_t from, to;
    bool jumped_into; /* set by macho_image_find_jumps_in */
} MachoStraightRange;

/* In one pass over the code: for each range, whether a direct branch outside [from, to) jumps into (from, to], so the
 * code there is reached other than straight from the instruction at from. Jumps through registers (switch tables)
 * are not seen. */
void macho_image_find_jumps_in(const MachoImage *img, MachoStraightRange *ranges, size_t range_count);

/* Whether the code in [from, to) of img takes the address of target_vmaddr (adrp/add, or adr). */
bool macho_image_refers_to(const MachoImage *img, uint64_t from, uint64_t to, uint64_t target_vmaddr);

uint64_t macho_find_prologue_back(const uint8_t *text, size_t text_size, uint64_t text_vmaddr, uint64_t pc,
                                  size_t max_back_bytes);
bool macho_is_prologue_start(uint32_t insn);
/* The function pc lies in, by the image's function starts: [*start, *end), *end being the next function's start or
 * the end of the code; false when the image lists no function at or before pc, or its table is cut short. */
bool macho_image_function_bounds(const MachoImage *img, uint64_t pc, uint64_t *start, uint64_t *end);

/* ADRP Xd, label: the register and the 4 KiB page it gets. */
bool macho_decode_adrp(uint32_t insn, uint64_t pc, uint8_t *out_rd, uint64_t *out_page);
bool macho_decode_bl(uint32_t insn, uint64_t pc, uint64_t *out_target);
bool macho_decode_b(uint32_t insn, uint64_t pc, uint64_t *out_target);
bool macho_decode_ldrb_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_imm);
bool macho_decode_strb_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_imm);
/* LDR Xt / Wt, [Xn, #imm] (unsigned offset); out_offset is the byte offset (imm12 scaled by the access size). */
bool macho_decode_ldr_x_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset);
bool macho_decode_ldr_w_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset);
/* STR Wt, [Xn, #imm] (unsigned offset); out_offset is the byte offset. */
bool macho_decode_str_w_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset);
/* STR Xt, [Xn, #imm] (unsigned offset); out_offset is the byte offset. */
bool macho_decode_str_x_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset);
/* LDRSW Xt, [Xn, #imm] and LDRSB Wt, [Xn, #imm] (unsigned offset); out_offset is the byte offset. */
bool macho_decode_ldrsw_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset);
bool macho_decode_ldrsb_w_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset);
/* LDUR Xt, [Xn, #imm] with a positive offset. */
bool macho_decode_ldur_x(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset);
/* SUB Xd, Xn, #imm (unshifted). */
bool macho_decode_sub_imm(uint32_t insn, uint8_t *out_rd, uint8_t *out_rn, uint32_t *out_imm);
/* AND Xd, Xn, #~1: the pointer without the tag in its bit 0. */
bool macho_decode_clear_bit0(uint32_t insn, uint8_t *out_rd, uint8_t *out_rn);
/* CMP Wn, #imm (SUBS WZR, Wn, #imm12, unshifted). */
bool macho_decode_cmp_w_imm(uint32_t insn, uint8_t *out_rn, uint32_t *out_imm);
/* TBNZ Rt, #bit, label: the register and the bit tested. */
bool macho_decode_tbnz(uint32_t insn, uint8_t *out_rt, uint32_t *out_bit);
bool macho_decode_add_imm(uint32_t insn, uint8_t *out_rd, uint8_t *out_rn, uint32_t *out_imm);
/* ADD Xd, Xn, Xm (shifted register, no shift). */
bool macho_decode_add_reg(uint32_t insn, uint8_t *out_rd, uint8_t *out_rn, uint8_t *out_rm);
/* MOV Xd, Xm (ORR Xd, XZR, Xm). */
bool macho_decode_mov_reg(uint32_t insn, uint8_t *out_rd, uint8_t *out_rm);
/* MOV Wd, Wm (ORR Wd, WZR, Wm). */
bool macho_decode_mov_wreg(uint32_t insn, uint8_t *out_rd, uint8_t *out_rm);
/* MOVZ or MOVN into a W or X register: the value it leaves there, zero-extended from 32 bits for a W register. */
bool macho_decode_mov_wide(uint32_t insn, uint8_t *out_rd, uint64_t *out_value);
bool macho_is_ret(uint32_t insn);
bool macho_is_cmp_w0_zero(uint32_t insn);
bool macho_is_cset_eq(uint32_t insn, uint8_t expected_rd);
uint32_t macho_encode_movz_w_imm16(uint8_t rd, uint16_t imm16);

/* An image dyld loaded: section pointers are addresses plus the slide. */
struct mach_header_64;
bool macho_image_from_header(const struct mach_header_64 *hdr, int64_t slide, MachoImage *out);
/* An arm64 Mach-O read from disk (anchor_probe): section pointers are file offsets, every read bounds-checked. */
bool macho_image_from_file(const uint8_t *slice, size_t size, MachoImage *out);
void *macho_image_ptr(const MachoImage *img, uint64_t unslid_vmaddr);

/* Convenience wrappers operating on a MachoImage. */
uint64_t macho_image_find_string(const MachoImage *img, const char *needle);
/* The calls to a function: up to cap pcs of a `bl` or a `b` (a tail call) to target, in address order, and whether
 * some code forms its address with an adrp/add pair or adr, to call it through a register. */
typedef struct {
    uint64_t target;
    uint64_t *pcs;
    size_t cap;
    size_t count;
    bool address_taken;
} MachoCallQuery;

/* Every query in one pass over the code. Pointers to the function stored in data are not seen. */
void macho_image_find_calls(const MachoImage *img, MachoCallQuery *queries, size_t query_count);
uint64_t macho_image_find_func_by_string(const MachoImage *img, const char *needle, size_t max_back_bytes,
                                         uint64_t *out_xref_pc);

#endif
