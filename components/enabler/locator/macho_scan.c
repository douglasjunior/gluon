#include "locator/macho_scan.h"

#include <string.h>

#include <mach-o/loader.h>
#include <mach/machine.h>

uint32_t macho_read_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

uint32_t macho_read_u32_vm(const MachoImage *img, uint64_t vmaddr) {
    if (vmaddr < img->text_vmaddr || vmaddr + 4 > img->text_vmaddr + img->text_size) {
        return 0;
    }
    return macho_read_u32_le(img->text + (size_t)(vmaddr - img->text_vmaddr));
}

uint64_t macho_find_cstring(const uint8_t *cstring, size_t cstring_size, uint64_t cstring_vmaddr, const char *needle) {
    if (!cstring || !needle || needle[0] == '\0' || cstring_size == 0) return 0;
    size_t nlen = strlen(needle) + 1; /* include NUL terminator for exact C-string match */
    if (nlen > cstring_size) return 0;

    size_t pos = 0;
    while (pos < cstring_size) {
        const uint8_t *nul = memchr(cstring + pos, '\0', cstring_size - pos);
        size_t str_len = nul ? (size_t)(nul - (cstring + pos)) : (cstring_size - pos);
        if (nul && str_len + 1 == nlen && memcmp(cstring + pos, needle, nlen) == 0) {
            return cstring_vmaddr + pos;
        }
        pos += str_len + 1;
    }
    return 0;
}

enum {
    /* x0..x18 and x30: what a call may overwrite. */
    GPR_CALL_CLOBBERED = ((1u << 19) - 1) | (1u << 30),
};

static uint32_t gpr_bit(uint32_t reg) {
    return macho_gpr_bit(reg);
}

static bool is_conditional_branch(uint32_t insn) {
    /* B.cond, BC.cond, CBZ/CBNZ, TBZ/TBNZ: the next instruction is still reached on this path. */
    return (insn & 0xff000000u) == 0x54000000u || (insn & 0x7e000000u) == 0x34000000u ||
           (insn & 0x7e000000u) == 0x36000000u;
}

static bool is_return_or_indirect_jump(uint32_t insn) {
    /* RET Xn, BR Xn, and the pointer-authenticating RETAA/RETAB, BRAA/BRAB, BRAAZ/BRABZ */
    return (insn & 0xfffffc1fu) == 0xd65f0000u || (insn & 0xfffffc1fu) == 0xd61f0000u ||
           (insn & 0xfffffbffu) == 0xd65f0bffu || (insn & 0xfefff800u) == 0xd61f0800u;
}

bool macho_insn_is_indirect_jump(uint32_t insn) {
    /* BR Xn, and the pointer-authenticating BRAA/BRAB, BRAAZ/BRABZ */
    return (insn & 0xfffffc1fu) == 0xd61f0000u || (insn & 0xfefff800u) == 0xd61f0800u;
}

static bool is_call(uint32_t insn) {
    /* BL, BLR Xn, and the pointer-authenticating BLRAA/BLRAB, BLRAAZ/BLRABZ */
    return (insn & 0xfc000000u) == 0x94000000u || (insn & 0xfffffc1fu) == 0xd63f0000u ||
           (insn & 0xfefff800u) == 0xd63f0800u;
}

bool macho_insn_leaves_straight_line(uint32_t insn) {
    /* B, RET, BR, and BRK and UDF, which trap */
    return (insn & 0xfc000000u) == 0x14000000u || is_return_or_indirect_jump(insn) ||
           (insn & 0xffe0001fu) == 0xd4200000u || (insn & 0xffff0000u) == 0;
}

/* The fields of a load or store that say what it writes. */
typedef struct {
    uint32_t rt, rt2, rn, rs;
    uint32_t size; /* bits 31:30 */
    uint32_t opc;  /* bits 23:22 */
    bool simd;     /* bit 26: the data registers are SIMD and FP ones */
} LoadStore;

static LoadStore load_store_fields(uint32_t insn) {
    return (LoadStore){.rt = insn & 0x1fu,
                       .rt2 = (insn >> 10) & 0x1fu,
                       .rn = (insn >> 5) & 0x1fu,
                       .rs = (insn >> 16) & 0x1fu,
                       .size = insn >> 30,
                       .opc = (insn >> 22) & 0x3u,
                       .simd = (insn & (1u << 26)) != 0};
}

/* Exclusive, ordered and compare-and-swap: a load fills Rt (and Rt2 for a pair), a store-exclusive its status in Rs,
 * a compare-and-swap the old value in Rs (and Rs + 1 for a pair). */
static uint32_t exclusive_writes(uint32_t insn, LoadStore f) {
    bool load = (insn & (1u << 22)) != 0, pair_or_cas = (insn & (1u << 21)) != 0, ordered = (insn & (1u << 23)) != 0;
    bool casp = pair_or_cas && !ordered && f.rt2 == 31 && (insn >> 31) == 0;
    uint32_t written = gpr_bit(f.rs);
    if (casp && f.rs < 30) written |= gpr_bit(f.rs + 1);
    if (load && !(ordered && pair_or_cas)) written |= gpr_bit(f.rt) | (pair_or_cas ? gpr_bit(f.rt2) : 0);
    return written;
}

/* Pairs: a GPR load fills both registers; pre- and post-index (bits 24:23 = 11 or 01) write the base back. */
static uint32_t pair_writes(uint32_t insn, LoadStore f) {
    uint32_t index = (insn >> 23) & 0x3u;
    bool load = (insn & (1u << 22)) != 0;
    uint32_t written = !f.simd && load ? gpr_bit(f.rt) | gpr_bit(f.rt2) : 0;
    return written | (index == 1 || index == 3 ? gpr_bit(f.rn) : 0);
}

/* A single register load: opc 01 zero-extends, 10 and 11 sign-extend; size 11 with opc 10 is a prefetch. */
static bool loads_gpr(LoadStore f) {
    return !f.simd && f.opc != 0 && !(f.size == 3 && f.opc == 2);
}

/* Single register, with an unsigned offset (bit 24) or, below, the forms bits 21 and 11:10 pick. */
static uint32_t single_writes(uint32_t insn, LoadStore f) {
    uint32_t data = loads_gpr(f) ? gpr_bit(f.rt) : 0;
    if (insn & (1u << 24)) return data;
    uint32_t form = (insn >> 10) & 0x3u;
    if (!(insn & (1u << 21))) return data | (form == 1 || form == 3 ? gpr_bit(f.rn) : 0); /* post-, pre-index */
    if (form == 0) { /* atomics fill Rt with the old value; ST64BV and ST64BV0 put a status in Rs */
        bool st64bv = (insn & 0xffe0ec00u) == 0xf820a000u;
        return f.simd ? 0 : gpr_bit(f.rt) | (st64bv ? gpr_bit(f.rs) : 0);
    }
    if (form & 1) return gpr_bit(f.rt) | (insn & (1u << 11) ? gpr_bit(f.rn) : 0); /* LDRAA/LDRAB */
    return data;                                                                  /* register offset */
}

static uint32_t load_store_writes(uint32_t insn) {
    LoadStore f = load_store_fields(insn);
    if ((insn & 0xfffffc00u) == 0xf83fd000u) { /* LD64B fills Rt..Rt+7 */
        return f.rt <= 23 ? 0xffu << f.rt : ~0u << f.rt;
    }
    /* The most common form first: a single register with an unsigned offset, no write-back. */
    if ((insn & 0x3b000000u) == 0x39000000u) return loads_gpr(f) ? gpr_bit(f.rt) : 0;
    if ((insn & 0x3f000000u) == 0x08000000u) return exclusive_writes(insn, f);
    if ((insn & 0x3b000000u) == 0x18000000u) return !f.simd && f.size != 3 ? gpr_bit(f.rt) : 0; /* literal; 11: PRFM */
    if ((insn & 0x3a000000u) == 0x28000000u) return pair_writes(insn, f);
    if ((insn & 0x3a000000u) == 0x38000000u) return single_writes(insn, f);
    if ((insn & 0xbe000000u) == 0x0c000000u) return insn & (1u << 23) ? gpr_bit(f.rn) : 0; /* SIMD structures */
    return gpr_bit(f.rt) | gpr_bit(f.rn) | gpr_bit(f.rs); /* the other classes (RCpc, tags, SWPP): assume all */
}

uint32_t macho_insn_written_gprs(uint32_t insn) {
    bool load_store = (insn & 0x0a000000u) == 0x08000000u, branch_or_system = (insn & 0x1c000000u) == 0x14000000u;
    /* Data processing writes Rd; where Rd is not a GPR, this only forgets more. */
    if (!load_store && !branch_or_system) return gpr_bit(insn & 0x1fu);
    if (load_store) return load_store_writes(insn);
    if (is_call(insn) || (insn & 0xff000000u) == 0xd4000000u) return GPR_CALL_CLOBBERED; /* calls, SVC and the like */
    if (macho_insn_leaves_straight_line(insn) || is_conditional_branch(insn)) return 0;
    if ((insn & 0xfffff01fu) == 0xd503201fu) { /* HINT: a few of them write a fixed register */
        uint32_t op = (insn >> 5) & 0x7fu;
        if (op == 7 || (op >= 24 && op <= 31)) return gpr_bit(30); /* XPACLRI; PACIASP, AUTIASP and the like */
        if (op == 8 || op == 10 || op == 12 || op == 14)
            return gpr_bit(17);           /* PACIA1716, PACIB1716, AUTIA1716, AUTIB1716 */
        if (op == 40) return gpr_bit(16); /* CHKFEAT X16 */
        return 0;
    }
    return gpr_bit(insn & 0x1fu); /* system instructions: MRS writes Rt; the others name no GPR there, or XZR */
}

uint32_t macho_insn_forgotten_gprs(uint32_t insn) {
    return macho_insn_leaves_straight_line(insn) ? ~0u : macho_insn_written_gprs(insn);
}

/* The pages adrp put in registers, as a scan for adrp/add pairs follows them; valid holds the registers whose page is
 * known. A page survives a `b`, because compilers hoist an adrp above a jump to the block that adds its offset, and
 * an add that lands exactly on the target is evidence enough; it does not survive ret or br, which end a function. */
typedef struct {
    uint64_t page[32];
    uint32_t valid;
} PageRegisters;

/* One instruction of that scan: the address an add forms from a known page, or that an adr forms (the linker turns a
 * near adrp/add pair into adr), or 0. keep_page says which pages are worth following; NULL for all. */
static inline __attribute__((always_inline)) uint64_t page_step(PageRegisters *p, uint32_t insn, uint64_t pc,
                                                                const uint64_t *keep_page, size_t keep_count) {
    uint8_t rd = 0, rn = 0;
    uint32_t imm12 = 0;
    uint64_t page = 0, formed = 0;
    if (macho_decode_adr(insn, pc, &rd, &formed)) {
        p->valid &= ~gpr_bit(rd);
        return formed;
    }
    if (macho_decode_adrp(insn, pc, &rd, &page)) {
        bool keep = keep_page == NULL;
        for (size_t k = 0; k < keep_count && !keep; k++) keep = keep_page[k] == page;
        if (keep) {
            p->page[rd] = page;
            p->valid |= gpr_bit(rd);
        } else {
            p->valid &= ~gpr_bit(rd);
        }
        return 0;
    }
    if (p->valid == 0) return 0;
    if (macho_decode_add_imm(insn, &rd, &rn, &imm12) && (p->valid & gpr_bit(rn))) formed = p->page[rn] + imm12;
    p->valid &= is_return_or_indirect_jump(insn) ? 0 : ~macho_insn_written_gprs(insn);
    return formed;
}

static inline __attribute__((always_inline)) void track_adrp_add_insn(uint32_t insn, uint64_t pc, PageRegisters *pages,
                                                                      MachoRefQuery *queries, size_t query_count,
                                                                      size_t *open) {
    uint64_t formed = page_step(pages, insn, pc, NULL, 0);
    if (!formed) return;
    for (size_t q = 0; q < query_count; q++) {
        MachoRefQuery *query = &queries[q];
        if (query->count < query->cap && formed == query->target) {
            query->pcs[query->count++] = pc;
            if (query->count == query->cap) (*open)--;
        }
    }
}

static void find_xrefs_in(const uint8_t *text, size_t text_size, uint64_t text_vmaddr, MachoRefQuery *queries,
                          size_t query_count) {
    size_t open = 0;
    for (size_t q = 0; q < query_count; q++) {
        queries[q].count = 0;
        if (queries[q].target && queries[q].cap) open++;
    }
    if (!text || text_size < 8) return;
    PageRegisters pages = {.valid = 0};
    size_t aligned_size = text_size & ~(size_t)3;
    for (size_t off = 0; off < aligned_size && open > 0; off += ARM64_INSN_BYTES) {
        track_adrp_add_insn(macho_read_u32_le(text + off), text_vmaddr + off, &pages, queries, query_count, &open);
    }
}

void macho_image_find_xrefs(const MachoImage *img, MachoRefQuery *queries, size_t query_count) {
    find_xrefs_in(img->text, img->text_size, img->text_vmaddr, queries, query_count);
}

size_t macho_find_address_xrefs(const uint8_t *text, size_t text_size, uint64_t text_vmaddr, uint64_t target_vmaddr,
                                uint64_t *out_pcs, size_t max_results) {
    if (!out_pcs || max_results == 0 || target_vmaddr == 0) return 0;
    MachoRefQuery query = {.target = target_vmaddr, .pcs = out_pcs, .cap = max_results};
    find_xrefs_in(text, text_size, text_vmaddr, &query, 1);
    return query.count;
}

bool macho_is_prologue_start(uint32_t insn) {
    /* sub sp, sp, #imm12 (64-bit) */
    if ((insn & 0xffc003ffu) == 0xd10003ffu) return true;
    /* stp Xt1, Xt2, [sp, #-imm]! (64-bit pre-indexed with negative imm7) */
    if ((insn & 0xffe003e0u) == 0xa9a003e0u) return true;
    return false;
}

static bool has_stack_stp_soon(const uint8_t *text, size_t text_size, size_t off) {
    size_t limit = off + 24;
    if (limit > (text_size & ~(size_t)3)) limit = text_size & ~(size_t)3;
    for (size_t p = off + 4; p < limit; p += 4) {
        uint32_t next = macho_read_u32_le(text + p);
        /* stp Xt1, Xt2, [sp, #imm] (signed offset or pre-indexed, 64-bit) */
        if ((next & 0xffc003e0u) == 0xa90003e0u || (next & 0xffe003e0u) == 0xa9a003e0u) {
            return true;
        }
    }
    return false;
}

/* Whether a function starts at off: its prologue, with a `sub sp` taken only when a stack `stp` follows soon, since
 * code also moves sp in the middle of a function; *start is the function's first instruction, a PACIBSP, BTI C or
 * other prologue instruction just before included. */
static bool function_starts_at(const uint8_t *text, size_t text_size, size_t off, size_t *start) {
    uint32_t insn = macho_read_u32_le(text + off);
    if (!macho_is_prologue_start(insn)) return false;
    if ((insn & 0xffc003ffu) == 0xd10003ffu && !has_stack_stp_soon(text, text_size, off)) return false;
    *start = off;
    if (off >= 4) {
        uint32_t prev = macho_read_u32_le(text + off - 4);
        if (prev == 0xd503237fu || prev == 0xd503245fu || macho_is_prologue_start(prev)) *start = off - 4;
    }
    return true;
}

uint64_t macho_find_prologue_back(const uint8_t *text, size_t text_size, uint64_t text_vmaddr, uint64_t pc,
                                  size_t max_back_bytes) {
    if (!text || pc < text_vmaddr || pc >= text_vmaddr + text_size) return 0;
    size_t start_off = (size_t)(pc - text_vmaddr) & ~(size_t)3;
    size_t min_off = start_off > max_back_bytes ? start_off - max_back_bytes : 0;

    for (size_t off = start_off; off >= min_off; off -= 4) {
        size_t start = 0;
        if (function_starts_at(text, text_size, off, &start)) return text_vmaddr + start;
        if (off == 0) break;
    }
    return 0;
}

/* The next ULEB128 value at *p before end; false at the end or on a malformed one. */
static bool read_uleb128(const uint8_t **p, const uint8_t *end, uint64_t *out) {
    uint64_t value = 0;
    for (unsigned shift = 0; *p < end && shift < 64; shift += 7) {
        uint8_t byte = *(*p)++;
        value |= (uint64_t)(byte & 0x7fu) << shift;
        if (!(byte & 0x80u)) {
            *out = value;
            return true;
        }
    }
    return false;
}

bool macho_image_function_bounds(const MachoImage *img, uint64_t pc, uint64_t *start, uint64_t *end) {
    const uint8_t *p = img->function_starts, *stop = p + img->function_starts_size;
    uint64_t addr = img->image_vmaddr, delta = 0, found = 0;
    if (!p) return false;
    for (;;) {
        if (!read_uleb128(&p, stop, &delta)) return false; /* a table cut short or malformed */
        if (!delta) break;
        addr += delta;
        if (addr > pc) {
            if (!found) return false;
            *start = found;
            *end = addr;
            return true;
        }
        found = addr;
    }
    if (!found) return false;
    *start = found;
    *end = img->text_vmaddr + img->text_size;
    return true;
}

bool macho_decode_adrp(uint32_t insn, uint64_t pc, uint8_t *out_rd, uint64_t *out_page) {
    if ((insn & 0x9f000000u) != 0x90000000u) return false;
    uint32_t immlo = (insn >> 29) & 0x3u;
    uint32_t immhi = (insn >> 5) & 0x7ffffu;
    int64_t imm = (int64_t)((immhi << 2) | immlo);
    if (imm & 0x100000) imm -= 0x200000;
    if (out_rd) *out_rd = (uint8_t)(insn & 0x1fu);
    if (out_page) *out_page = (pc & ~0xfffULL) + (uint64_t)(imm << 12);
    return true;
}

bool macho_decode_bl(uint32_t insn, uint64_t pc, uint64_t *out_target) {
    if ((insn & 0xfc000000u) != 0x94000000u) return false;
    int32_t imm26 = (int32_t)(insn & 0x03ffffffu);
    if (imm26 & 0x02000000) imm26 -= 0x04000000;
    if (out_target) *out_target = pc + (uint64_t)((int64_t)imm26 << 2);
    return true;
}

bool macho_decode_b(uint32_t insn, uint64_t pc, uint64_t *out_target) {
    if ((insn & 0xfc000000u) != 0x14000000u) return false;
    int32_t imm26 = (int32_t)(insn & 0x03ffffffu);
    if (imm26 & 0x02000000) imm26 -= 0x04000000;
    if (out_target) *out_target = pc + (uint64_t)((int64_t)imm26 << 2);
    return true;
}

bool macho_decode_ldrb_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_imm) {
    if ((insn & 0xffc00000u) != 0x39400000u) return false;
    if (out_rt) *out_rt = (uint8_t)(insn & 0x1fu);
    if (out_rn) *out_rn = (uint8_t)((insn >> 5) & 0x1fu);
    if (out_imm) *out_imm = (insn >> 10) & 0xfffu;
    return true;
}

bool macho_decode_strb_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_imm) {
    if ((insn & 0xffc00000u) != 0x39000000u) return false;
    if (out_rt) *out_rt = (uint8_t)(insn & 0x1fu);
    if (out_rn) *out_rn = (uint8_t)((insn >> 5) & 0x1fu);
    if (out_imm) *out_imm = (insn >> 10) & 0xfffu;
    return true;
}

static bool decode_load_store_unsigned(uint32_t insn, uint32_t opcode, uint32_t scale, uint8_t *out_rt, uint8_t *out_rn,
                                       uint32_t *out_offset) {
    if ((insn & 0xffc00000u) != opcode) return false;
    if (out_rt) *out_rt = (uint8_t)(insn & 0x1fu);
    if (out_rn) *out_rn = (uint8_t)((insn >> 5) & 0x1fu);
    if (out_offset) *out_offset = ((insn >> 10) & 0xfffu) * scale;
    return true;
}

bool macho_decode_ldr_x_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset) {
    return decode_load_store_unsigned(insn, 0xf9400000u, 8, out_rt, out_rn, out_offset);
}

bool macho_decode_ldr_w_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset) {
    return decode_load_store_unsigned(insn, 0xb9400000u, 4, out_rt, out_rn, out_offset);
}

bool macho_decode_str_w_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset) {
    return decode_load_store_unsigned(insn, 0xb9000000u, 4, out_rt, out_rn, out_offset);
}

bool macho_decode_str_x_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset) {
    return decode_load_store_unsigned(insn, 0xf9000000u, 8, out_rt, out_rn, out_offset);
}

bool macho_decode_ldrsw_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset) {
    return decode_load_store_unsigned(insn, 0xb9800000u, 4, out_rt, out_rn, out_offset);
}

bool macho_decode_ldrsb_w_imm(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset) {
    return decode_load_store_unsigned(insn, 0x39c00000u, 1, out_rt, out_rn, out_offset);
}

bool macho_decode_ldur_x(uint32_t insn, uint8_t *out_rt, uint8_t *out_rn, uint32_t *out_offset) {
    /* The mask keeps the sign bit of imm9, so a negative offset does not match. */
    if ((insn & 0xfff00c00u) != 0xf8400000u) return false;
    if (out_rt) *out_rt = (uint8_t)(insn & 0x1fu);
    if (out_rn) *out_rn = (uint8_t)((insn >> 5) & 0x1fu);
    if (out_offset) *out_offset = (insn >> 12) & 0xffu;
    return true;
}

bool macho_decode_sub_imm(uint32_t insn, uint8_t *out_rd, uint8_t *out_rn, uint32_t *out_imm) {
    if ((insn & 0xffc00000u) != 0xd1000000u) return false;
    if (out_rd) *out_rd = (uint8_t)(insn & 0x1fu);
    if (out_rn) *out_rn = (uint8_t)((insn >> 5) & 0x1fu);
    if (out_imm) *out_imm = (insn >> 10) & 0xfffu;
    return true;
}

bool macho_decode_clear_bit0(uint32_t insn, uint8_t *out_rd, uint8_t *out_rn) {
    if ((insn & 0xfffffc00u) != 0x927ff800u) return false;
    if (out_rd) *out_rd = (uint8_t)(insn & 0x1fu);
    if (out_rn) *out_rn = (uint8_t)((insn >> 5) & 0x1fu);
    return true;
}

bool macho_decode_cmp_w_imm(uint32_t insn, uint8_t *out_rn, uint32_t *out_imm) {
    if ((insn & 0xffc0001fu) != 0x7100001fu) return false;
    if (out_rn) *out_rn = (uint8_t)((insn >> 5) & 0x1fu);
    if (out_imm) *out_imm = (insn >> 10) & 0xfffu;
    return true;
}

bool macho_decode_tbnz(uint32_t insn, uint8_t *out_rt, uint32_t *out_bit) {
    if ((insn & 0x7f000000u) != 0x37000000u) return false;
    if (out_rt) *out_rt = (uint8_t)(insn & 0x1fu);
    if (out_bit) *out_bit = ((insn >> 31) << 5) | ((insn >> 19) & 0x1fu);
    return true;
}

bool macho_decode_add_imm(uint32_t insn, uint8_t *out_rd, uint8_t *out_rn, uint32_t *out_imm) {
    if ((insn & 0xffc00000u) != 0x91000000u) return false;
    if (out_rd) *out_rd = (uint8_t)(insn & 0x1fu);
    if (out_rn) *out_rn = (uint8_t)((insn >> 5) & 0x1fu);
    if (out_imm) *out_imm = (insn >> 10) & 0xfffu;
    return true;
}

bool macho_decode_add_reg(uint32_t insn, uint8_t *out_rd, uint8_t *out_rn, uint8_t *out_rm) {
    if ((insn & 0xffe0fc00u) != 0x8b000000u) return false;
    if (out_rd) *out_rd = (uint8_t)(insn & 0x1fu);
    if (out_rn) *out_rn = (uint8_t)((insn >> 5) & 0x1fu);
    if (out_rm) *out_rm = (uint8_t)((insn >> 16) & 0x1fu);
    return true;
}

bool macho_decode_mov_reg(uint32_t insn, uint8_t *out_rd, uint8_t *out_rm) {
    if ((insn & 0xffe0ffe0u) != 0xaa0003e0u) return false;
    if (out_rd) *out_rd = (uint8_t)(insn & 0x1fu);
    if (out_rm) *out_rm = (uint8_t)((insn >> 16) & 0x1fu);
    return true;
}

bool macho_decode_mov_wide(uint32_t insn, uint8_t *out_rd, uint64_t *out_value) {
    /* MOVZ and MOVN, W or X: imm16 shifted by 16 * hw, inverted for MOVN, truncated to 32 bits for a W register. */
    uint32_t op = insn & 0x7f800000u;
    bool movn = op == 0x12800000u, movz = op == 0x52800000u;
    bool wide = (insn & (1u << 31)) != 0;
    uint32_t hw = (insn >> 21) & 0x3u;
    if ((!movn && !movz) || (!wide && hw > 1)) return false;
    uint64_t value = (uint64_t)((insn >> 5) & 0xffffu) << (16 * hw);
    if (movn) value = ~value;
    if (!wide) value &= 0xffffffffu;
    if (out_rd) *out_rd = (uint8_t)(insn & 0x1fu);
    if (out_value) *out_value = value;
    return true;
}

bool macho_decode_mov_wreg(uint32_t insn, uint8_t *out_rd, uint8_t *out_rm) {
    /* ORR Wd, WZR, Wm */
    if ((insn & 0xffe0ffe0u) != 0x2a0003e0u) return false;
    if (out_rd) *out_rd = (uint8_t)(insn & 0x1fu);
    if (out_rm) *out_rm = (uint8_t)((insn >> 16) & 0x1fu);
    return true;
}

bool macho_is_ret(uint32_t insn) {
    return insn == 0xd65f03c0u;
}

bool macho_is_cmp_w0_zero(uint32_t insn) {
    return insn == 0x7100001fu;
}

bool macho_is_cset_eq(uint32_t insn, uint8_t expected_rd) {
    return (insn & 0xffffffe0u) == 0x1a9f17e0u && (insn & 0x1fu) == expected_rd;
}

uint32_t macho_encode_movz_w_imm16(uint8_t rd, uint16_t imm16) {
    return 0x52800000u | ((uint32_t)imm16 << 5) | (uint32_t)(rd & 31u);
}

/* The load commands an image is read from. */
typedef struct {
    const struct section_64 *text;
    const struct section_64 *cstring;
    const struct segment_command_64 *text_segment;
    const struct segment_command_64 *linkedit;
    const struct linkedit_data_command *function_starts;
} ImageCommands;

/* Finds __TEXT,__text, __TEXT,__cstring and the function starts. available is how many bytes after hdr may be read
 * (a file), or 0 for an image dyld mapped, whose load commands are trusted. */
static bool find_image_commands(const struct mach_header_64 *hdr, size_t available, ImageCommands *out) {
    memset(out, 0, sizeof(*out));
    if (hdr->magic != MH_MAGIC_64) return false;
    if (available && sizeof(*hdr) + hdr->sizeofcmds > available) return false;
    const uint8_t *cmd = (const uint8_t *)(hdr + 1);
    for (uint32_t c = 0; c < hdr->ncmds; c++) {
        const struct load_command *lc = (const struct load_command *)cmd;
        if (available && (lc->cmdsize < sizeof(*lc) || cmd + lc->cmdsize > (const uint8_t *)hdr + available)) {
            return false;
        }
        const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
        bool segment = lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(*seg);
        if (segment && strcmp(seg->segname, "__TEXT") == 0 &&
            sizeof(*seg) + (size_t)seg->nsects * sizeof(struct section_64) <= lc->cmdsize) {
            out->text_segment = seg;
            const struct section_64 *sects = (const struct section_64 *)(seg + 1);
            for (uint32_t s = 0; s < seg->nsects; s++) {
                if (strcmp(sects[s].sectname, "__text") == 0) out->text = &sects[s];
                if (strcmp(sects[s].sectname, "__cstring") == 0) out->cstring = &sects[s];
            }
        } else if (segment && strcmp(seg->segname, "__LINKEDIT") == 0) {
            out->linkedit = seg;
        } else if (lc->cmd == LC_FUNCTION_STARTS && lc->cmdsize >= sizeof(struct linkedit_data_command)) {
            out->function_starts = (const struct linkedit_data_command *)lc;
        }
        cmd += lc->cmdsize;
    }
    return out->text && out->cstring;
}

bool macho_image_from_header(const struct mach_header_64 *hdr, int64_t slide, MachoImage *out) {
    memset(out, 0, sizeof(*out));
    ImageCommands c;
    if (!hdr || !find_image_commands(hdr, 0, &c)) return false;
    *out = (MachoImage){
        .text = (const uint8_t *)(uintptr_t)(c.text->addr + (uint64_t)slide),
        .text_size = (size_t)c.text->size,
        .text_vmaddr = c.text->addr,
        .cstring = (const uint8_t *)(uintptr_t)(c.cstring->addr + (uint64_t)slide),
        .cstring_size = (size_t)c.cstring->size,
        .cstring_vmaddr = c.cstring->addr,
        .slide = slide,
    };
    /* dyld maps __LINKEDIT, where the function starts are, at its address. */
    if (c.function_starts && c.linkedit && c.text_segment && c.function_starts->dataoff >= c.linkedit->fileoff) {
        uint64_t vm = c.linkedit->vmaddr + (c.function_starts->dataoff - c.linkedit->fileoff);
        out->function_starts = (const uint8_t *)(uintptr_t)(vm + (uint64_t)slide);
        out->function_starts_size = c.function_starts->datasize;
        out->image_vmaddr = c.text_segment->vmaddr;
    }
    return true;
}

bool macho_image_from_file(const uint8_t *slice, size_t size, MachoImage *out) {
    memset(out, 0, sizeof(*out));
    const struct mach_header_64 *hdr = (const struct mach_header_64 *)slice;
    ImageCommands c;
    if (size < sizeof(*hdr) || hdr->cputype != CPU_TYPE_ARM64 || !find_image_commands(hdr, size, &c) ||
        (uint64_t)c.text->offset + c.text->size > size || (uint64_t)c.cstring->offset + c.cstring->size > size) {
        return false;
    }
    *out = (MachoImage){
        .text = slice + c.text->offset,
        .text_size = (size_t)c.text->size,
        .text_vmaddr = c.text->addr,
        .cstring = slice + c.cstring->offset,
        .cstring_size = (size_t)c.cstring->size,
        .cstring_vmaddr = c.cstring->addr,
    };
    if (c.function_starts && c.text_segment &&
        (uint64_t)c.function_starts->dataoff + c.function_starts->datasize <= size) {
        out->function_starts = slice + c.function_starts->dataoff;
        out->function_starts_size = c.function_starts->datasize;
        out->image_vmaddr = c.text_segment->vmaddr;
    }
    return true;
}

void *macho_image_ptr(const MachoImage *img, uint64_t unslid_vmaddr) {
    if (!img || unslid_vmaddr == 0) return NULL;
    return (void *)(uintptr_t)(unslid_vmaddr + (uint64_t)img->slide);
}

uint64_t macho_image_find_string(const MachoImage *img, const char *needle) {
    return macho_find_cstring(img->cstring, img->cstring_size, img->cstring_vmaddr, needle);
}

uint64_t macho_image_find_func_by_string(const MachoImage *img, const char *needle, size_t max_back_bytes,
                                         uint64_t *out_xref_pc) {
    uint64_t str_vm = macho_image_find_string(img, needle);
    if (!str_vm) return 0;
    uint64_t xref_pc = 0; /* the first reference is the one the anchor files describe */
    if (macho_find_address_xrefs(img->text, img->text_size, img->text_vmaddr, str_vm, &xref_pc, 1) == 0) return 0;
    if (out_xref_pc) *out_xref_pc = xref_pc;
    return macho_find_prologue_back(img->text, img->text_size, img->text_vmaddr, xref_pc, max_back_bytes);
}

bool macho_image_refers_to(const MachoImage *img, uint64_t from, uint64_t to, uint64_t target_vmaddr) {
    uint64_t text_end = img->text_vmaddr + img->text_size;
    if (from < img->text_vmaddr) from = img->text_vmaddr;
    if (to > text_end) to = text_end;
    if (from >= to) return false;
    uint64_t xref_pc = 0;
    return macho_find_address_xrefs(img->text + (size_t)(from - img->text_vmaddr), (size_t)(to - from), from,
                                    target_vmaddr, &xref_pc, 1) == 1;
}

bool macho_decode_adr(uint32_t insn, uint64_t pc, uint8_t *out_rd, uint64_t *out_target) {
    if ((insn & 0x9f000000u) != 0x10000000u) return false;
    uint32_t imm = (((insn >> 5) & 0x7ffffu) << 2) | ((insn >> 29) & 0x3u);
    int64_t offset = (int64_t)((int32_t)(imm << 11) >> 11);
    if (out_rd) *out_rd = (uint8_t)(insn & 0x1fu);
    if (out_target) *out_target = pc + (uint64_t)offset;
    return true;
}

bool macho_decode_direct_branch(uint32_t insn, uint64_t pc, uint64_t *out_target) {
    int64_t offset = 0;
    if ((insn & 0xfc000000u) == 0x14000000u) { /* B */
        offset = (int64_t)((int32_t)(insn << 6) >> 6) * 4;
    } else if ((insn & 0xff000000u) == 0x54000000u ||
               (insn & 0x7e000000u) == 0x34000000u) { /* B.cond, BC.cond, CBZ/CBNZ */
        offset = (int64_t)((int32_t)(insn << 8) >> 13) * 4;
    } else if ((insn & 0x7e000000u) == 0x36000000u) { /* TBZ/TBNZ */
        offset = (int64_t)((int32_t)(insn << 13) >> 18) * 4;
    } else {
        return false;
    }
    if (out_target) *out_target = pc + (uint64_t)offset;
    return true;
}

bool macho_decode_tbz(uint32_t insn, uint64_t pc, uint8_t *out_rt, uint32_t *out_bit, uint64_t *out_target) {
    if ((insn & 0x7f000000u) != 0x36000000u) return false;
    if (out_rt) *out_rt = (uint8_t)(insn & 0x1fu);
    if (out_bit) *out_bit = ((insn >> 31) << 5) | ((insn >> 19) & 0x1fu);
    return macho_decode_direct_branch(insn, pc, out_target);
}

bool macho_decode_cbz(uint32_t insn, uint64_t pc, uint8_t *out_rt, uint64_t *out_target) {
    if ((insn & 0x7f000000u) != 0x34000000u) return false;
    if (out_rt) *out_rt = (uint8_t)(insn & 0x1fu);
    return macho_decode_direct_branch(insn, pc, out_target);
}

void macho_image_find_jumps_in(const MachoImage *img, MachoStraightRange *ranges, size_t range_count) {
    uint64_t lowest = UINT64_MAX, highest = 0; /* a jump whose target lies outside every range is skipped at once */
    for (size_t r = 0; r < range_count; r++) {
        ranges[r].jumped_into = false;
        if (ranges[r].from < lowest) lowest = ranges[r].from;
        if (ranges[r].to > highest) highest = ranges[r].to;
    }
    size_t aligned_size = img->text_size & ~(size_t)3;
    for (size_t off = 0; off < aligned_size; off += ARM64_INSN_BYTES) {
        uint64_t pc = img->text_vmaddr + off, target = 0;
        if (!macho_decode_direct_branch(macho_read_u32_le(img->text + off), pc, &target) || target <= lowest ||
            target > highest) {
            continue;
        }
        for (size_t r = 0; r < range_count; r++) {
            MachoStraightRange *range = &ranges[r];
            if ((pc < range->from || pc >= range->to) && target > range->from && target <= range->to) {
                range->jumped_into = true;
            }
        }
    }
}

void macho_image_find_calls(const MachoImage *img, MachoCallQuery *queries, size_t query_count) {
    enum { CALL_QUERY_MAX = 8 };
    uint64_t target_pages[CALL_QUERY_MAX]; /* only adrp to a target's page can start a reference to it */
    size_t page_count = 0;
    for (size_t q = 0; q < query_count; q++) {
        queries[q].count = 0;
        queries[q].address_taken = false;
        if (q < CALL_QUERY_MAX) target_pages[page_count++] = queries[q].target & ~(uint64_t)0xfff;
    }
    PageRegisters pages = {.valid = 0};
    size_t aligned_size = img->text_size & ~(size_t)3;
    for (size_t off = 0; off < aligned_size; off += ARM64_INSN_BYTES) {
        uint64_t pc = img->text_vmaddr + off, target = 0;
        uint32_t insn = macho_read_u32_le(img->text + off);
        bool jumps = (insn & 0x7c000000u) == 0x14000000u; /* B or BL */
        if (jumps) target = pc + (uint64_t)((int64_t)((int32_t)(insn << 6) >> 6) * ARM64_INSN_BYTES);
        uint64_t formed = query_count <= CALL_QUERY_MAX ? page_step(&pages, insn, pc, target_pages, page_count)
                                                        : page_step(&pages, insn, pc, NULL, 0);
        if (!jumps && !formed) continue;
        for (size_t q = 0; q < query_count; q++) {
            MachoCallQuery *query = &queries[q];
            if (formed && formed == query->target) query->address_taken = true;
            if (jumps && target == query->target && query->count < query->cap) query->pcs[query->count++] = pc;
        }
    }
}
