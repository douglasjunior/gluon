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
} MachoImage;

/* Pure buffer-based ARM64 / Mach-O scanning helpers (no dyld dependency, unit-testable). */
uint32_t macho_read_u32_le(const uint8_t *p);
uint32_t macho_read_u32_vm(const MachoImage *img, uint64_t vmaddr);

uint64_t macho_find_cstring(const uint8_t *cstring, size_t cstring_size, uint64_t cstring_vmaddr, const char *needle);

size_t macho_find_adrp_add_xrefs(const uint8_t *text, size_t text_size, uint64_t text_vmaddr, uint64_t target_vmaddr,
                                 uint64_t *out_pcs, size_t max_results);
/* The general-purpose registers (bit n for xn, n < 31) an instruction may write, never fewer than it does: its
 * destination, what a load fills (signed, atomic and exclusive ones included) and a pre- or post-index writes back,
 * x0..x18 and x30 for a call, all of them for b, br and ret, after which the next instruction is not reached in a
 * straight line. A forward scan that forgets these never keeps a value the code overwrote. */
uint32_t macho_insn_written_gprs(uint32_t insn);

/* Whether the code in [from, to) of img takes the address of target_vmaddr with an adrp/add pair. */
bool macho_image_refers_to(const MachoImage *img, uint64_t from, uint64_t to, uint64_t target_vmaddr);

uint64_t macho_find_prologue_back(const uint8_t *text, size_t text_size, uint64_t text_vmaddr, uint64_t pc,
                                  size_t max_back_bytes);
bool macho_is_prologue_start(uint32_t insn);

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
/* CMP Wn, #imm (SUBS WZR, Wn, #imm12, unshifted). */
bool macho_decode_cmp_w_imm(uint32_t insn, uint8_t *out_rn, uint32_t *out_imm);
/* TBNZ Rt, #bit, label: the register and the bit tested. */
bool macho_decode_tbnz(uint32_t insn, uint8_t *out_rt, uint32_t *out_bit);
bool macho_decode_add_imm(uint32_t insn, uint8_t *out_rd, uint8_t *out_rn, uint32_t *out_imm);
/* ADD Xd, Xn, Xm (shifted register, no shift). */
bool macho_decode_add_reg(uint32_t insn, uint8_t *out_rd, uint8_t *out_rn, uint8_t *out_rm);
/* MOV Xd, Xm (ORR Xd, XZR, Xm). */
bool macho_decode_mov_reg(uint32_t insn, uint8_t *out_rd, uint8_t *out_rm);
bool macho_decode_mov_imm16(uint32_t insn, uint8_t *out_rd, uint32_t *out_imm);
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
/* The pcs of the `bl` instructions that call target_vmaddr, in address order, at most max_results of them. */
size_t macho_image_find_calls_to(const MachoImage *img, uint64_t target_vmaddr, uint64_t *out_pcs, size_t max_results);
uint64_t macho_image_find_func_by_string(const MachoImage *img, const char *needle, size_t max_back_bytes,
                                         uint64_t *out_xref_pc);

#endif
