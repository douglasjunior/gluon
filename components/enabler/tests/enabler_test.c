#include "core/crash_guard.h"
#include "core/enabler_config.h"
#include "core/enabler_io.h"
#include "core/enabler_process.h"
#include "core/enabler_status.h"
#include "features/ceg_guids.h"
#include "features/ceg_run.h"
#include "features/ceg_servicecall.h"
#include "features/compat_proto.h"
#include "features/native_build_policy.h"
#include "locator/arm64_paths.h"
#include "locator/arm64_values.h"
#include "features/compat_webui_layout.h"
#include "features/env_filter.h"
#include "features/terminate_policy.h"
#include "features/webpatch_rules.h"
#include "gluon_test.h"
#include "locator/anchor_db.h"
#include "locator/macho_identity.h"
#include "tools/macho_stubs.h"
#include "locator/macho_scan.h"
#include "locator/steamclient_locate.h"
#include "locator/steamservice_locate.h"
#include "tests/fixtures/arm64_snippets.h"

#include <dirent.h>
#include <fcntl.h>
#include <libkern/OSByteOrder.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <mach/machine.h>
#include <signal.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* anchors/ holds one file, the reference of the newest tested Steam build. Tests take its name, build and UUID from
 * it, so that replacing it for another build needs no change here. */
#define SHIPPED_ANCHORS_DIR GLUON_ENABLER_DIR "/anchors"

/* The number of files in anchors/, dot files aside; name gets the last one read. */
static size_t shipped_anchor_files(char *name, size_t cap) {
    DIR *d = opendir(SHIPPED_ANCHORS_DIR);
    GLUON_ASSERT(d != NULL);
    size_t count = 0;
    struct dirent *e;
    while ((e = readdir(d)) != NULL) {
        if (e->d_name[0] == '.') continue;
        snprintf(name, cap, "%s", e->d_name);
        count++;
    }
    closedir(d);
    return count;
}

static char *read_shipped_anchor_file(void) {
    char name[256];
    GLUON_ASSERT(shipped_anchor_files(name, sizeof(name)) == 1);
    char path[1024];
    snprintf(path, sizeof(path), "%s/%s", SHIPPED_ANCHORS_DIR, name);
    return enabler_read_file_bounded(path, 1024 * 1024, NULL);
}

static void load_shipped_anchors(AnchorDB *db) {
    char *json = read_shipped_anchor_file();
    GLUON_ASSERT(json != NULL);
    char err[192];
    GLUON_ASSERT(anchor_db_parse_json(json, db, err, sizeof(err)));
    db->loaded = true;
    free(json);
}

static void put_u32_le(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)(v & 0xffu);
    dst[1] = (uint8_t)((v >> 8) & 0xffu);
    dst[2] = (uint8_t)((v >> 16) & 0xffu);
    dst[3] = (uint8_t)((v >> 24) & 0xffu);
}

static void encode_insns(const uint32_t *insns, size_t count, uint8_t *out) {
    for (size_t i = 0; i < count; i++) put_u32_le(out + i * 4, insns[i]);
}

static uint32_t insn_adrp(uint8_t rd, uint64_t pc, uint64_t target_page) {
    int64_t delta = ((int64_t)target_page - (int64_t)(pc & ~0xfffULL)) >> 12;
    uint32_t imm = (uint32_t)delta & 0x1fffffu;
    return 0x90000000u | ((imm & 0x3u) << 29) | (((imm >> 2) & 0x7ffffu) << 5) | (rd & 31u);
}

static uint32_t insn_add_imm(uint8_t rd, uint8_t rn, uint32_t imm12) {
    return 0x91000000u | ((imm12 & 0xfffu) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}

static uint32_t insn_bl(uint64_t pc, uint64_t target) {
    int64_t off = ((int64_t)target - (int64_t)pc) >> 2;
    return 0x94000000u | ((uint32_t)off & 0x03ffffffu);
}

/* CBZ Xt, target. */
static uint32_t insn_cbz(uint8_t rt, uint64_t pc, uint64_t target) {
    return 0xb4000000u | ((((uint32_t)((target - pc) / 4)) & 0x7ffffu) << 5) | (rt & 31u);
}

/* ADR Xd, target. */
static uint32_t insn_adr(uint8_t rd, uint64_t pc, uint64_t target) {
    uint32_t offset = (uint32_t)(target - pc) & 0x1fffffu;
    return 0x10000000u | ((offset & 3u) << 29) | ((offset >> 2) << 5) | (rd & 31u);
}

static uint32_t insn_b(uint64_t pc, uint64_t target) {
    int64_t off = ((int64_t)target - (int64_t)pc) >> 2;
    return 0x14000000u | ((uint32_t)off & 0x03ffffffu);
}

static uint32_t insn_ldrb(uint8_t rt, uint8_t rn, uint32_t offset) {
    return 0x39400000u | ((offset & 0xfffu) << 10) | ((rn & 31u) << 5) | (rt & 31u);
}

/* LDR Xt / Wt, [Xn, #offset] with the offset a multiple of the access size. */
static uint32_t insn_ldr(bool wide, uint8_t rt, uint8_t rn, uint32_t offset) {
    uint32_t size = wide ? 8 : 4;
    return (wide ? 0xf9400000u : 0xb9400000u) | (((offset / size) & 0xfffu) << 10) | ((rn & 31u) << 5) | (rt & 31u);
}

static uint32_t insn_str_w(uint8_t rt, uint8_t rn, uint32_t offset) {
    return 0xb9000000u | (((offset / 4) & 0xfffu) << 10) | ((rn & 31u) << 5) | (rt & 31u);
}

/* Points the adrp/add pair at code[at] at target (the register is the pair's own). */
static void reencode_adrp_add(uint32_t *code, uint64_t text_vm, size_t at, uint64_t target) {
    uint64_t pc = text_vm + at * 4;
    uint8_t rd = (uint8_t)(code[at] & 31u);
    code[at] = insn_adrp(rd, pc, target & ~0xfffULL);
    code[at + 1] = insn_add_imm(rd, rd, (uint32_t)(target & 0xfff));
}

static void test_encodings_match_the_decoders(void) {
    uint8_t rt = 0, rn = 0, rm = 0;
    uint32_t offset = 0;
    GLUON_ASSERT(macho_decode_ldrb_imm(insn_ldrb(9, 20, 0x818), &rt, &rn, &offset));
    GLUON_ASSERT(rt == 9 && rn == 20 && offset == 0x818);
    GLUON_ASSERT(macho_decode_ldr_x_imm(insn_ldr(true, 9, 19, 0x1e8), &rt, &rn, &offset));
    GLUON_ASSERT(rt == 9 && rn == 19 && offset == 0x1e8);
    GLUON_ASSERT(macho_decode_ldr_w_imm(insn_ldr(false, 9, 19, 0x178), &rt, &rn, &offset));
    GLUON_ASSERT(rt == 9 && rn == 19 && offset == 0x178);
    GLUON_ASSERT(macho_decode_str_w_imm(insn_str_w(8, 19, 0x194), &rt, &rn, &offset));
    GLUON_ASSERT(rt == 8 && rn == 19 && offset == 0x194);
    /* mov x19, x0 and add x0, x8, x22 as the assembler wrote them. */
    GLUON_ASSERT(macho_decode_mov_reg(0xaa0003f3u, &rt, &rm) && rt == 19 && rm == 0);
    GLUON_ASSERT(!macho_decode_mov_reg(0x910083fdu, &rt, &rm));
    GLUON_ASSERT(macho_decode_add_reg(0x8b160100u, &rt, &rn, &rm) && rt == 0 && rn == 8 && rm == 22);
    GLUON_ASSERT(!macho_decode_add_reg(0x910083fdu, &rt, &rn, &rm));
    uint64_t page = 0;
    GLUON_ASSERT(macho_decode_adrp(insn_adrp(8, 0x10004, 0x31000), 0x10004, &rt, &page) && rt == 8 && page == 0x31000);
    GLUON_ASSERT(!macho_decode_adrp(insn_add_imm(8, 8, 0x98), 0x10004, &rt, &page));
}

static void test_macho_cstring_lookup(void) {
    const uint8_t cstrings[] = "hello\0CCompatManager::BIsCompatibilityToolEnabled\0tail\0";
    GLUON_ASSERT(macho_find_cstring(cstrings, sizeof(cstrings) - 1, 0x20000, "BIsCompatibilityToolEnabled") == 0);
    GLUON_ASSERT(macho_find_cstring(cstrings, sizeof(cstrings) - 1, 0x20000,
                                    "CCompatManager::BIsCompatibilityToolEnabled") == 0x20006);
}

static void test_macho_adrp_xrefs_and_decode(void) {
    uint8_t text_buf[sizeof(k_arm64_test_insns)];
    encode_insns(k_arm64_test_insns, sizeof(k_arm64_test_insns) / 4, text_buf);

    uint64_t pcs[4];
    GLUON_ASSERT(
        macho_find_address_xrefs(text_buf, sizeof(text_buf), 0x10000, 0x20010, pcs, sizeof(pcs) / sizeof(pcs[0])) == 1);
    GLUON_ASSERT(pcs[0] == 0x1000c);
    GLUON_ASSERT(macho_find_prologue_back(text_buf, sizeof(text_buf), 0x10000, pcs[0], 64) == 0x10000);

    uint8_t rt = 0, rn = 0;
    uint32_t imm = 0;
    GLUON_ASSERT(macho_decode_ldrb_imm(k_arm64_test_insns[4], &rt, &rn, &imm));
    GLUON_ASSERT(rt == 8 && rn == 19 && imm == 0x810);

    uint64_t target = 0;
    GLUON_ASSERT(macho_decode_bl(k_arm64_test_insns[5], 0x10014, &target) && target == 0x10020);
    uint64_t wide = 0;
    GLUON_ASSERT(macho_decode_mov_wide(k_arm64_test_insns[6], &rt, &wide) && rt == 8 && wide == 2000);
    GLUON_ASSERT(macho_decode_b(k_arm64_test_insns[7], 0x10018 + 4, &target) && target == 0x10024);
}

static void test_macho_image_refers_to_only_inside_the_window(void) {
    uint32_t code[6] = {0xd10103ffu, 0xa9014ff4u, insn_adrp(1, 0x10008, 0x20000), insn_add_imm(1, 1, 0x10),
                        0xd503201fu, 0xd65f03c0u};
    uint8_t text[sizeof(code)];
    encode_insns(code, 6, text);
    MachoImage img = {.text = text, .text_size = sizeof(text), .text_vmaddr = 0x10000};
    GLUON_ASSERT(macho_image_refers_to(&img, 0x10000, 0x10018, 0x20010));
    GLUON_ASSERT(!macho_image_refers_to(&img, 0x10000, 0x10018, 0x20018));
    /* A window that ends between the adrp and its add, or starts after them, sees no reference. */
    GLUON_ASSERT(!macho_image_refers_to(&img, 0x10000, 0x1000c, 0x20010));
    GLUON_ASSERT(!macho_image_refers_to(&img, 0x10010, 0x10018, 0x20010));
    GLUON_ASSERT(macho_image_refers_to(&img, 0xff00, 0x20000, 0x20010));
}

static void assert_written(uint32_t insn, uint32_t expected) {
    uint32_t written = macho_insn_written_gprs(insn);
    if (written != expected) fprintf(stderr, "  insn 0x%08x writes 0x%08x, expected 0x%08x\n", insn, written, expected);
    GLUON_ASSERT(written == expected);
}

static uint32_t x(unsigned reg) {
    return 1u << reg;
}

static void test_macho_insn_written_gprs(void) {
    const uint32_t call_clobbered = ((1u << 19) - 1) | x(30);
    /* Calls take x0..x18 and x30; jumps write nothing. */
    assert_written(0x94000001u, call_clobbered);     /* bl */
    assert_written(0xd63f0100u, call_clobbered);     /* blr x8 */
    assert_written(0xd65f03c0u, 0);                  /* ret */
    assert_written(0xd65f0020u, 0);                  /* ret x1 */
    assert_written(0xd61f0100u, 0);                  /* br x8 */
    assert_written(0x14000000u, 0);                  /* b */
    assert_written(0xd63f091fu, call_clobbered);     /* blraaz x8 */
    assert_written(0xd73f0909u, call_clobbered);     /* blraa x8, x9 */
    assert_written(0xd65f0bffu, 0);                  /* retaa */
    assert_written(0x54000011u, 0);                  /* bc.ne */
    assert_written(0xd4001001u, call_clobbered);     /* svc #0x80 */
    assert_written(0xf83fd020u, 0xffu);              /* ld64b x0, [x1]: x0..x7 */
    assert_written(0xf825b020u, x(0) | x(5));        /* st64bv x5, x0, [x1]: the status in x5 */
    assert_written(0xd503233fu, x(30));              /* paciasp signs x30 */
    assert_written(0xd50323bfu, x(30));              /* autiasp */
    assert_written(0xd50320ffu, x(30));              /* xpaclri */
    assert_written(0xd503211fu, x(17));              /* pacia1716 signs x17 */
    assert_written(0xd50321dfu, x(17));              /* autib1716 */
    assert_written(0xd503201fu, 0);                  /* nop */
    assert_written(0xd503213fu, 0);                  /* hint #9 */
    assert_written(0xd503251fu, x(16));              /* chkfeat x16 */
    assert_written(0x19218040u, x(0) | x(1) | x(2)); /* swpp x0, x1, [x2], at least both data registers */
    assert_written(0x540000e1u, 0);                  /* b.ne */
    assert_written(0xb4000000u, 0);                  /* cbz x0 */
    assert_written(0x8b170260u, x(0));               /* add x0, x19, x23 */
    assert_written(0x12800a21u, x(1));               /* mov w1, #-0x52 */
    /* Single register: every GPR load fills Rt, the signed ones included; SIMD and prefetch fill no GPR. */
    assert_written(0xb9400668u, x(8)); /* ldr w8, [x19, #4] */
    assert_written(0xb9800020u, x(0)); /* ldrsw x0, [x1] */
    assert_written(0x79800020u, x(0)); /* ldrsh x0, [x1] */
    assert_written(0x39c00020u, x(0)); /* ldrsb w0, [x1] */
    assert_written(0xb89fc020u, x(0)); /* ldursw x0, [x1, #-4] */
    assert_written(0xf8627820u, x(0)); /* ldr x0, [x1, x2, lsl #3] */
    assert_written(0xb9000668u, 0);    /* str w8, [x19, #4] */
    assert_written(0x38226820u, 0);    /* strb w0, [x1, x2] */
    assert_written(0x3dc00020u, 0);    /* ldr q0, [x1] */
    assert_written(0xf9800020u, 0);    /* prfm pldl1keep, [x1] */
    /* Pre- and post-index write their base back, SIMD ones too. */
    assert_written(0xf8408420u, x(0) | x(1)); /* ldr x0, [x1], #8 */
    assert_written(0xf8008c20u, x(1));        /* str x0, [x1, #8]! */
    assert_written(0x3c810420u, x(1));        /* str q0, [x1], #16 */
    assert_written(0xf8201c20u, x(0) | x(1)); /* ldraa x0, [x1, #8]! */
    /* Literal loads. */
    assert_written(0x58000000u, x(0)); /* ldr x0, <literal> */
    assert_written(0x9c000000u, 0);    /* ldr q0, <literal> */
    /* Atomics fill Rt; exclusives fill Rt on a load and the status register on a store; CAS fills Rs. */
    assert_written(0xf8220020u, x(0)); /* ldadd x2, x0, [x1] */
    assert_written(0xf8228020u, x(0)); /* swp x2, x0, [x1] */
    assert_written(0xc8037c22u, x(3)); /* stxr w3, x2, [x1] */
    assert_written(0xc85f7c20u, x(0)); /* ldxr x0, [x1] */
    assert_written(0xc8dffc20u, x(0)); /* ldar x0, [x1] */
    assert_written(0xc89ffc20u, 0);    /* stlr x0, [x1] */
    assert_written(0xc8a37c22u, x(3)); /* cas x3, x2, [x1] */
    /* Pairs. */
    assert_written(0xa9400820u, x(0) | x(2));   /* ldp x0, x2, [x1] */
    assert_written(0xa8c17bfdu, x(29) | x(30)); /* ldp x29, x30, [sp], #0x10 */
    assert_written(0xa9be4ff4u, 0);             /* stp x20, x19, [sp, #-0x20]! (sp is not a GPR here) */
    assert_written(0xa9bf0820u, x(1));          /* stp x0, x2, [x1, #-16]! */
    assert_written(0xad400420u, 0);             /* ldp q0, q1, [x1] */
    /* SIMD structures write back only their base. */
    assert_written(0x4cdf7020u, x(1)); /* ld1 {v0.16b}, [x1], #16 */
    assert_written(0x4c407020u, 0);    /* ld1 {v0.16b}, [x1] */
}

static void test_macho_insn_leaves_straight_line(void) {
    GLUON_ASSERT(macho_insn_leaves_straight_line(0x14000000u));  /* b */
    GLUON_ASSERT(macho_insn_leaves_straight_line(0xd65f03c0u));  /* ret */
    GLUON_ASSERT(macho_insn_leaves_straight_line(0xd65f0020u));  /* ret x1 */
    GLUON_ASSERT(macho_insn_leaves_straight_line(0xd61f0100u));  /* br x8 */
    GLUON_ASSERT(macho_insn_leaves_straight_line(0xd65f0bffu));  /* retaa */
    GLUON_ASSERT(macho_insn_leaves_straight_line(0xd65f0fffu));  /* retab */
    GLUON_ASSERT(macho_insn_leaves_straight_line(0xd61f091fu));  /* braaz x8 */
    GLUON_ASSERT(macho_insn_leaves_straight_line(0xd71f0909u));  /* braa x8, x9 */
    GLUON_ASSERT(macho_insn_leaves_straight_line(0xd4200020u));  /* brk #1 */
    GLUON_ASSERT(macho_insn_is_indirect_jump(0xd61f0120u));      /* br x9 */
    GLUON_ASSERT(macho_insn_is_indirect_jump(0xd71f0801u));      /* braa x0, x1 */
    GLUON_ASSERT(macho_insn_is_indirect_jump(0xd71f0c43u));      /* brab x2, x3 */
    GLUON_ASSERT(macho_insn_is_indirect_jump(0xd61f089fu));      /* braaz x4 */
    GLUON_ASSERT(macho_insn_is_indirect_jump(0xd61f0cbfu));      /* brabz x5 */
    GLUON_ASSERT(!macho_insn_is_indirect_jump(0xd65f03c0u));     /* ret */
    GLUON_ASSERT(!macho_insn_is_indirect_jump(0xd65f0bffu));     /* retaa */
    GLUON_ASSERT(!macho_insn_is_indirect_jump(0xd73f0801u));     /* blraa x0, x1 */
    GLUON_ASSERT(macho_insn_leaves_straight_line(0x00000000u));  /* udf #0 */
    GLUON_ASSERT(!macho_insn_leaves_straight_line(0xd4001001u)); /* svc #0x80 returns */
    GLUON_ASSERT(!macho_insn_leaves_straight_line(0xd73f0909u)); /* blraa x8, x9 */
    GLUON_ASSERT(!macho_insn_leaves_straight_line(0x94000001u)); /* bl */
    GLUON_ASSERT(!macho_insn_leaves_straight_line(0xb4000000u)); /* cbz x0 */
    GLUON_ASSERT(!macho_insn_leaves_straight_line(0x540000e1u)); /* b.ne */
}

static void test_macho_decode_direct_branch(void) {
    uint64_t target = 0;
    uint8_t rt = 0;
    GLUON_ASSERT(macho_decode_direct_branch(0x14000002u, 0x1000, &target) && target == 0x1008); /* b +8 */
    GLUON_ASSERT(macho_decode_direct_branch(0x17ffffffu, 0x1000, &target) && target == 0xffc);  /* b -4 */
    GLUON_ASSERT(macho_decode_direct_branch(0x540000e1u, 0x1000, &target) && target == 0x101c); /* b.ne +0x1c */
    GLUON_ASSERT(macho_decode_direct_branch(0x37000080u, 0x1000, &target) && target == 0x1010); /* tbnz w0, #0 */
    GLUON_ASSERT(macho_decode_direct_branch(0xb4fffe00u, 0x1000, &target) && target == 0xfc0);  /* cbz x0, -0x40 */
    GLUON_ASSERT(!macho_decode_direct_branch(0x94000001u, 0x1000, &target));                    /* bl */
    GLUON_ASSERT(macho_decode_cbz(0x34000180u, 0x1000, &rt, &target) && rt == 0 && target == 0x1030); /* cbz w0 */
    GLUON_ASSERT(!macho_decode_cbz(0x35000180u, 0x1000, &rt, &target));                               /* cbnz w0 */
    GLUON_ASSERT(macho_decode_direct_branch(0x54000011u, 0x1000, &target) && target == 0x1000);       /* bc.ne +0 */
    GLUON_ASSERT(macho_decode_adr(0x100091a3u, 0x1000, &rt, &target) && rt == 3 && target == 0x2234); /* adr +0x1234 */
    GLUON_ASSERT(macho_decode_adr(0x10ffffc4u, 0x1004, &rt, &target) && rt == 4 && target == 0xffc);  /* adr -8 */
    GLUON_ASSERT(!macho_decode_adr(0x90000003u, 0x1000, &rt, &target));                               /* adrp */
    uint32_t bit = 9;
    GLUON_ASSERT(macho_decode_tbz(0x36000080u, 0x1000, &rt, &bit, &target) && rt == 0 && bit == 0 &&
                 target == 0x1010);                                           /* tbz w0, #0 */
    GLUON_ASSERT(!macho_decode_tbz(0x37000080u, 0x1000, &rt, &bit, &target)); /* tbnz */
    GLUON_ASSERT(macho_decode_tbz(0xb6080040u, 0x1000, &rt, &bit, &target) && rt == 0 && bit == 33 &&
                 target == 0x1008); /* tbz x0, #33, +8: b5 adds 32 */
}

static bool jumped_into(const MachoImage *img, uint64_t from, uint64_t to) {
    MachoStraightRange range = {.from = from, .to = to};
    macho_image_find_jumps_in(img, &range, 1);
    return range.jumped_into;
}

static void test_macho_image_find_jumps_in(void) {
    uint32_t code[8] = {0xd503201fu, 0xd503201fu, 0xd503201fu, 0xd503201fu,
                        0xd503201fu, 0xd503201fu, 0xd503201fu, 0xd65f03c0u};
    uint8_t text[sizeof(code)];
    const uint64_t vm = 0x10000;
    MachoImage img = {.text = text, .text_size = sizeof(text), .text_vmaddr = vm};

    encode_insns(code, 8, text);
    GLUON_ASSERT(!jumped_into(&img, vm + 4, vm + 16));

    code[6] = 0x17fffffdu; /* b -12, from outside into the range */
    encode_insns(code, 8, text);
    GLUON_ASSERT(jumped_into(&img, vm + 4, vm + 16));
    /* A jump to the range's first instruction comes from before the value was set: it does not count. */
    GLUON_ASSERT(!jumped_into(&img, vm + 12, vm + 20));

    code[6] = 0xd503201fu;
    code[2] = 0x14000002u; /* b +8, inside the range */
    encode_insns(code, 8, text);
    GLUON_ASSERT(!jumped_into(&img, vm + 4, vm + 16));

    /* Several ranges in one pass. */
    code[6] = 0x17fffffdu; /* b -12, into the first range only */
    encode_insns(code, 8, text);
    MachoStraightRange ranges[] = {{.from = vm + 4, .to = vm + 16}, {.from = vm + 16, .to = vm + 20}};
    macho_image_find_jumps_in(&img, ranges, 2);
    GLUON_ASSERT(ranges[0].jumped_into && !ranges[1].jumped_into);
}

static void test_macho_image_find_xrefs_answers_several_targets_in_one_pass(void) {
    uint32_t code[8] = {insn_adrp(1, 0x10000, 0x20000),
                        insn_add_imm(1, 1, 0x10),
                        insn_adrp(2, 0x10008, 0x20000),
                        insn_add_imm(2, 2, 0x40),
                        insn_add_imm(3, 1, 0x10) /* x1 no longer a page */,
                        insn_adrp(4, 0x10014, 0x21000),
                        insn_add_imm(4, 4, 0x10),
                        0xd65f03c0u};
    uint8_t text[sizeof(code)];
    encode_insns(code, 8, text);
    MachoImage img = {.text = text, .text_size = sizeof(text), .text_vmaddr = 0x10000};
    uint64_t a[4], b[4], c[1];
    MachoRefQuery queries[] = {{.target = 0x20010, .pcs = a, .cap = 4},
                               {.target = 0x20040, .pcs = b, .cap = 4},
                               {.target = 0x21010, .pcs = c, .cap = 1}};
    macho_image_find_xrefs(&img, queries, 3);
    GLUON_ASSERT(queries[0].count == 1 && a[0] == 0x10004);
    /* adr forms an address too. */
    code[4] = insn_adr(5, 0x10010, 0x20040);
    encode_insns(code, 8, text);
    macho_image_find_xrefs(&img, queries, 3);
    GLUON_ASSERT(queries[1].count == 2 && b[1] == 0x10010);
    code[4] = insn_add_imm(3, 1, 0x10);
    encode_insns(code, 8, text);
    macho_image_find_xrefs(&img, queries, 3);
    GLUON_ASSERT(queries[1].count == 1 && b[0] == 0x1000c);
    GLUON_ASSERT(queries[2].count == 1 && c[0] == 0x10018);
}

static void and_join(void *into, const void *other) {
    *(uint32_t *)into &= *(const uint32_t *)other;
}

/* The paths of a forward scan: each target gets the join of the branches to it, joined again with the path that
 * falls through; a stopped path resumes only at a target. */
static void test_arm64_paths_join_what_each_path_carries(void) {
    uint32_t state = 0xff, targets[ARM64_PATHS_MAX];
    Arm64Paths paths;
    arm64_paths_init(&paths, &state, targets, sizeof(state), and_join);
    GLUON_ASSERT(arm64_paths_at(&paths, 0x1000) && !arm64_paths_skip(&paths));
    state = 0x0f;
    GLUON_ASSERT(arm64_paths_branch(&paths, 0x1010)); /* carries 0x0f */
    state = 0x3c;
    GLUON_ASSERT(arm64_paths_branch(&paths, 0x1010)); /* the same target: 0x0f & 0x3c */
    state = 0xf0;
    GLUON_ASSERT(arm64_paths_branch(&paths, 0x1008)); /* another target, its own state */
    GLUON_ASSERT(arm64_paths_skip(&paths));
    arm64_paths_stop(&paths); /* a b: nothing falls through */
    GLUON_ASSERT(!arm64_paths_at(&paths, 0x1004));
    GLUON_ASSERT(arm64_paths_at(&paths, 0x1008) && state == 0xf0); /* only the branch's state */
    state = 0x3f;                                                  /* the path writes */
    GLUON_ASSERT(arm64_paths_at(&paths, 0x1010) && state == 0x0c); /* falls through and joins both branches */
    GLUON_ASSERT(!arm64_paths_skip(&paths));

    /* Any number of branches to one target. */
    arm64_paths_init(&paths, &state, targets, sizeof(state), and_join);
    for (size_t k = 0; k <= ARM64_PATHS_MAX; k++) GLUON_ASSERT(arm64_paths_branch(&paths, 0x3000));

    /* Eight targets ahead at once, not nine. */
    arm64_paths_init(&paths, &state, targets, sizeof(state), and_join);
    for (uint64_t k = 1; k <= ARM64_PATHS_MAX; k++) GLUON_ASSERT(arm64_paths_branch(&paths, 0x2000 + 4 * k));
    GLUON_ASSERT(!arm64_paths_branch(&paths, 0x2000 + 4 * (ARM64_PATHS_MAX + 1)));
    arm64_paths_restart(&paths);
    GLUON_ASSERT(!arm64_paths_skip(&paths) && arm64_paths_at(&paths, 0x2004));
}

/* LC_FUNCTION_STARTS: ULEB128 offsets from the image's start; a pc lies in the last function that starts at or
 * before it. */
static void test_macho_image_function_bounds_reads_the_function_starts(void) {
    static const uint8_t starts[] = {0x80, 0x20, 0x10, 0x84, 0x01,
                                     0x80, 0x80, 0x01, 0x00}; /* +0x1000, +0x10, +0x84, +0x4000 */
    MachoImage img = {.text_vmaddr = 0x1000,
                      .text_size = 0x5000,
                      .function_starts = starts,
                      .function_starts_size = sizeof(starts),
                      .image_vmaddr = 0};
    uint64_t start = 0, end = 0;
    GLUON_ASSERT(macho_image_function_bounds(&img, 0x1000, &start, &end) && start == 0x1000 && end == 0x1010);
    GLUON_ASSERT(macho_image_function_bounds(&img, 0x100c, &start, &end) && start == 0x1000 && end == 0x1010);
    GLUON_ASSERT(macho_image_function_bounds(&img, 0x1090, &start, &end) && start == 0x1010 && end == 0x1094);
    GLUON_ASSERT(macho_image_function_bounds(&img, 0x1100, &start, &end) && start == 0x1094 && end == 0x5094);
    GLUON_ASSERT(macho_image_function_bounds(&img, 0x5100, &start, &end) && start == 0x5094 && end == 0x6000);
    GLUON_ASSERT(!macho_image_function_bounds(&img, 0xffc, &start, &end)); /* before every function */
    img.function_starts_size = 6; /* cut inside the last offset, before the end mark */
    GLUON_ASSERT(!macho_image_function_bounds(&img, 0x1100, &start, &end));
    img.function_starts = NULL;
    GLUON_ASSERT(!macho_image_function_bounds(&img, 0x1000, &start, &end));
}

/* An image read from a file finds its function starts at their file offset. */
static void test_macho_image_from_file_finds_the_function_starts(void) {
    static uint8_t image[1024];
    memset(image, 0, sizeof(image));
    struct {
        struct mach_header_64 header;
        struct segment_command_64 text;
        struct section_64 sections[2];
        struct linkedit_data_command starts;
    } c = {0};
    c.header = (struct mach_header_64){.magic = MH_MAGIC_64,
                                       .cputype = CPU_TYPE_ARM64,
                                       .filetype = MH_DYLIB,
                                       .ncmds = 2,
                                       .sizeofcmds = sizeof(c) - sizeof(struct mach_header_64)};
    c.text = (struct segment_command_64){.cmd = LC_SEGMENT_64,
                                         .cmdsize = sizeof(struct segment_command_64) + 2 * sizeof(struct section_64),
                                         .segname = "__TEXT",
                                         .vmaddr = 0x4000,
                                         .nsects = 2};
    c.sections[0] =
        (struct section_64){.sectname = "__text", .segname = "__TEXT", .addr = 0x4200, .size = 0x40, .offset = 0x200};
    c.sections[1] = (struct section_64){
        .sectname = "__cstring", .segname = "__TEXT", .addr = 0x4240, .size = 0x10, .offset = 0x240};
    c.starts = (struct linkedit_data_command){
        .cmd = LC_FUNCTION_STARTS, .cmdsize = sizeof(struct linkedit_data_command), .dataoff = 0x300, .datasize = 4};
    memcpy(image, &c, sizeof(c));
    static const uint8_t starts[] = {0x80, 0x04, 0x20, 0x00}; /* 0x4200, 0x4220 */
    memcpy(image + 0x300, starts, sizeof(starts));
    MachoImage img;
    GLUON_ASSERT(macho_image_from_file(image, sizeof(image), &img));
    uint64_t start = 0, end = 0;
    GLUON_ASSERT(macho_image_function_bounds(&img, 0x4230, &start, &end) && start == 0x4220 && end == 0x4240);

    /* A table that runs past the file is not read. */
    GLUON_ASSERT(macho_image_from_file(image, 0x302, &img) && img.function_starts == NULL);
}

/* An image dyld mapped finds its function starts in __LINKEDIT at its address, which is not its file offset. */
static void test_macho_image_from_header_finds_the_function_starts(void) {
    static uint64_t memory[0x1100 / 8]; /* the image as mapped: __TEXT at 0x1000, __LINKEDIT at 0x1c00 */
    uint8_t *mapped = (uint8_t *)memory;
    memset(mapped, 0, sizeof(memory));
    struct {
        struct mach_header_64 header;
        struct segment_command_64 text;
        struct section_64 sections[2];
        struct segment_command_64 linkedit;
        struct linkedit_data_command starts;
    } c = {0};
    c.header = (struct mach_header_64){.magic = MH_MAGIC_64,
                                       .cputype = CPU_TYPE_ARM64,
                                       .filetype = MH_DYLIB,
                                       .ncmds = 3,
                                       .sizeofcmds = sizeof(c) - sizeof(struct mach_header_64)};
    c.text = (struct segment_command_64){.cmd = LC_SEGMENT_64,
                                         .cmdsize = sizeof(struct segment_command_64) + 2 * sizeof(struct section_64),
                                         .segname = "__TEXT",
                                         .vmaddr = 0x1000,
                                         .nsects = 2};
    c.sections[0] = (struct section_64){.sectname = "__text", .segname = "__TEXT", .addr = 0x1200, .size = 0x40};
    c.sections[1] = (struct section_64){.sectname = "__cstring", .segname = "__TEXT", .addr = 0x1240, .size = 0x10};
    c.linkedit = (struct segment_command_64){.cmd = LC_SEGMENT_64,
                                             .cmdsize = sizeof(struct segment_command_64),
                                             .segname = "__LINKEDIT",
                                             .vmaddr = 0x1c00,
                                             .fileoff = 0x800};
    c.starts = (struct linkedit_data_command){
        .cmd = LC_FUNCTION_STARTS, .cmdsize = sizeof(struct linkedit_data_command), .dataoff = 0x810, .datasize = 4};
    memcpy(mapped, &c, sizeof(c));
    static const uint8_t starts[] = {0x80, 0x04, 0x20, 0x00}; /* 0x1200, 0x1220 */
    memcpy(mapped + 0xc10, starts, sizeof(starts));           /* __LINKEDIT's 0x1c00 + (0x810 - 0x800), as mapped */
    int64_t slide = (int64_t)((uintptr_t)mapped - 0x1000);
    MachoImage img;
    GLUON_ASSERT(macho_image_from_header((const struct mach_header_64 *)(const void *)mapped, slide, &img));
    uint64_t start = 0, end = 0;
    GLUON_ASSERT(macho_image_function_bounds(&img, 0x1230, &start, &end) && start == 0x1220 && end == 0x1240);
}

/* Where two paths meet, a register keeps a value only when both paths left the same one there. */
static void test_arm64_values_join_keeps_what_both_paths_know(void) {
    Arm64Values a = {0}, b = {0};
    arm64_values_step(&a, 0x52800021u, 0x1000); /* mov w1, #1 */
    arm64_values_step(&a, 0x52800042u, 0x1004); /* mov w2, #2 */
    arm64_values_step(&a, 0x52800063u, 0x1008); /* mov w3, #3 */
    arm64_values_step(&b, 0x52800021u, 0x2000); /* mov w1, #1 */
    arm64_values_step(&b, 0x52800062u, 0x2004); /* mov w2, #3 */
    arm64_values_join(&a, &b);
    GLUON_ASSERT(arm64_holds_constant(&a, 1) && a.value[1] == 1 && a.set_at[1] == 0x1000);
    GLUON_ASSERT(!arm64_holds_constant(&a, 2)); /* different values */
    GLUON_ASSERT(!arm64_holds_constant(&a, 3)); /* one path only */

    /* Addresses too. */
    Arm64Values c = {0}, d = {0};
    arm64_values_step(&c, insn_adrp(8, 0x1000, 0x20000), 0x1000);
    arm64_values_step(&c, insn_adrp(9, 0x1004, 0x20000), 0x1004);
    arm64_values_step(&d, insn_adrp(8, 0x2000, 0x20000), 0x2000);
    arm64_values_step(&d, insn_adrp(9, 0x2004, 0x30000), 0x2004);
    arm64_values_join(&c, &d);
    GLUON_ASSERT(arm64_holds_address(&c, 8) && !arm64_holds_address(&c, 9));
}

/* Direct calls and tail calls to each target, and code that forms a target's address, in one pass; past eight
 * targets the pass follows every page. */
static void test_macho_image_find_calls_answers_each_target(void) {
    uint32_t code[16];
    for (size_t i = 0; i < 16; i++) code[i] = 0xd503201fu;
    const uint64_t base = 0x10000;
    uint64_t targets[9];
    for (size_t q = 0; q < 9; q++) targets[q] = base + 0x1000 * (q + 1);
    code[0] = insn_bl(base, targets[0]);
    code[1] = insn_b(base + 4, targets[0]); /* a tail call */
    code[2] = insn_bl(base + 8, targets[8]);
    code[3] = insn_adrp(16, base + 12, targets[8] & ~0xfffULL); /* x16 = the last target */
    code[4] = insn_add_imm(16, 16, (uint32_t)(targets[8] & 0xfff));
    uint8_t text[sizeof(code)];
    encode_insns(code, 16, text);
    MachoImage img = {.text = text, .text_size = sizeof(text), .text_vmaddr = base};
    uint64_t pcs[9][4];
    MachoCallQuery queries[9];
    for (size_t q = 0; q < 9; q++) queries[q] = (MachoCallQuery){.target = targets[q], .pcs = pcs[q], .cap = 4};
    macho_image_find_calls(&img, queries, 9);
    GLUON_ASSERT(queries[0].count == 2 && pcs[0][0] == base && pcs[0][1] == base + 4 && !queries[0].address_taken);
    GLUON_ASSERT(queries[8].count == 1 && pcs[8][0] == base + 8 && queries[8].address_taken);
    GLUON_ASSERT(queries[1].count == 0 && !queries[1].address_taken);
}

static void test_arm64_values_follow_addresses_and_constants_through_straight_code(void) {
    uint32_t code[8] = {insn_adrp(8, 0x10000, 0x20000),
                        insn_add_imm(8, 8, 0x40),
                        0x12800a21u /* mov w1, #-82 */,
                        0x52800022u /* mov w2, #1 */,
                        0x94000010u /* bl: x0..x18 forgotten */,
                        0x52800063u /* mov w3, #3 */,
                        0x14000002u /* b: everything forgotten */,
                        0x52800064u /* mov w4, #4 */};
    uint8_t text[sizeof(code)];
    encode_insns(code, 8, text);
    MachoImage img = {.text = text, .text_size = sizeof(text), .text_vmaddr = 0x10000};

    Arm64Values at_call = arm64_values_at(&img, 0x10010, 16);
    GLUON_ASSERT(arm64_holds_address(&at_call, 8) && at_call.value[8] == 0x20040);
    GLUON_ASSERT(arm64_holds_constant(&at_call, 1) && (int32_t)at_call.value[1] == -82);
    GLUON_ASSERT(at_call.set_at[2] == 0x1000c);

    Arm64Values after_call = arm64_values_at(&img, 0x10018, 24);
    GLUON_ASSERT(!arm64_holds_address(&after_call, 8) && !arm64_holds_constant(&after_call, 1));
    GLUON_ASSERT(arm64_holds_constant(&after_call, 3));

    uint64_t value = 0, set_at = 0;
    GLUON_ASSERT(!arm64_constant_before(&img, 0x1001c, 28, 3, &value, &set_at)); /* past the b */
    GLUON_ASSERT(arm64_constant_before(&img, 0x10010, 16, 2, &value, &set_at) && value == 1 && set_at == 0x1000c);
}

/* A 64-bit image with two symbol stubs at 0x1000 and 0x100c, importing _B and _A through the indirect symbol table. */
static size_t build_stub_image(uint8_t *image, size_t cap) {
    memset(image, 0, cap);
    struct {
        struct mach_header_64 header;
        struct segment_command_64 text;
        struct section_64 stubs;
        struct symtab_command symtab;
        struct dysymtab_command dysymtab;
    } commands = {0};
    const uint32_t indirect_offset = 1024, symbols_offset = 1088, strings_offset = 1152;
    commands.header = (struct mach_header_64){.magic = MH_MAGIC_64,
                                              .cputype = CPU_TYPE_ARM64,
                                              .filetype = MH_DYLIB,
                                              .ncmds = 3,
                                              .sizeofcmds = sizeof(commands) - sizeof(struct mach_header_64)};
    commands.text =
        (struct segment_command_64){.cmd = LC_SEGMENT_64,
                                    .cmdsize = sizeof(struct segment_command_64) + sizeof(struct section_64),
                                    .segname = "__TEXT",
                                    .nsects = 1};
    commands.stubs = (struct section_64){.sectname = "__stubs",
                                         .segname = "__TEXT",
                                         .addr = 0x1000,
                                         .size = 24,
                                         .flags = S_SYMBOL_STUBS,
                                         .reserved1 = 1,
                                         .reserved2 = 12};
    commands.symtab = (struct symtab_command){.cmd = LC_SYMTAB,
                                              .cmdsize = sizeof(struct symtab_command),
                                              .symoff = symbols_offset,
                                              .nsyms = 2,
                                              .stroff = strings_offset,
                                              .strsize = 7};
    commands.dysymtab = (struct dysymtab_command){.cmd = LC_DYSYMTAB,
                                                  .cmdsize = sizeof(struct dysymtab_command),
                                                  .indirectsymoff = indirect_offset,
                                                  .nindirectsyms = 3};
    memcpy(image, &commands, sizeof(commands));
    const uint32_t indirect[] = {0, 1, 0};
    memcpy(image + indirect_offset, indirect, sizeof(indirect));
    struct nlist_64 symbols[2] = {{.n_un.n_strx = 1}, {.n_un.n_strx = 4}};
    memcpy(image + symbols_offset, symbols, sizeof(symbols));
    memcpy(image + strings_offset, "\0_A\0_B\0", 7);
    return strings_offset + 7;
}

static void test_macho_stub_import_name_reads_the_indirect_symbol_table(void) {
    static uint8_t image[2048];
    size_t size = build_stub_image(image, sizeof(image));
    GLUON_ASSERT(strcmp(macho_stub_import_name(image, size, 0x1000), "_B") == 0);
    GLUON_ASSERT(strcmp(macho_stub_import_name(image, size, 0x100c), "_A") == 0);
    GLUON_ASSERT(macho_stub_import_name(image, size, 0x1004) == NULL);     /* inside a stub */
    GLUON_ASSERT(macho_stub_import_name(image, size, 0x2000) == NULL);     /* not in the stubs */
    GLUON_ASSERT(macho_stub_import_name(image, 1100, 0x1000) == NULL);     /* the tables run past the image */
    GLUON_ASSERT(macho_stub_import_name(image, size - 1, 0x1000) == NULL); /* "_B" has no terminator in the image */

    /* A local or absolute indirect symbol names no import. */
    uint32_t local = 0x80000000u;
    memcpy(image + 1024 + 4, &local, sizeof(local)); /* the first stub's entry */
    GLUON_ASSERT(macho_stub_import_name(image, size, 0x1000) == NULL);

    /* A name outside the string table. */
    size = build_stub_image(image, sizeof(image));
    struct nlist_64 far = {.n_un.n_strx = 99};
    memcpy(image + 1088 + sizeof(far), &far, sizeof(far)); /* the symbol the first stub imports */
    GLUON_ASSERT(macho_stub_import_name(image, size, 0x1000) == NULL);

    /* Not a 64-bit Mach-O. */
    size = build_stub_image(image, sizeof(image));
    image[0] ^= 0xff;
    GLUON_ASSERT(macho_stub_import_name(image, size, 0x1000) == NULL);
}

static int g_judge_calls;
static NativeBuildVerdict g_judge_verdict;

static NativeBuildVerdict fake_judge(uint32_t appid) {
    (void)appid;
    g_judge_calls++;
    return g_judge_verdict;
}

static bool counts_with(bool steam_native, bool host_platform, NativeBuildVerdict verdict, int *judge_calls) {
    g_judge_calls = 0;
    g_judge_verdict = verdict;
    bool counts = native_build_counts(steam_native, host_platform, 550, fake_judge);
    *judge_calls = g_judge_calls;
    return counts;
}

static void test_native_build_counts_changes_only_a_native_answer_about_the_macos_build(void) {
    int calls = 0;
    /* Steam's "not native" stays, and so does any answer about the platform of the app's tool. */
    GLUON_ASSERT(!counts_with(false, true, NATIVE_BUILD_CANNOT_RUN, &calls) && calls == 0);
    GLUON_ASSERT(counts_with(true, false, NATIVE_BUILD_CANNOT_RUN, &calls) && calls == 0);
    GLUON_ASSERT(!counts_with(false, false, NATIVE_BUILD_CANNOT_RUN, &calls) && calls == 0);
    /* A native macOS build counts only when Steam's build check does not say it cannot run. */
    GLUON_ASSERT(!counts_with(true, true, NATIVE_BUILD_CANNOT_RUN, &calls) && calls == 1);
    GLUON_ASSERT(counts_with(true, true, NATIVE_BUILD_RUNS, &calls) && calls == 1);
    GLUON_ASSERT(counts_with(true, true, NATIVE_BUILD_UNKNOWN, &calls) && calls == 1);
}

static void test_native_build_verdict_follows_steams_rule(void) {
    GLUON_ASSERT(native_build_verdict(true, false) == NATIVE_BUILD_CANNOT_RUN);
    GLUON_ASSERT(native_build_verdict(true, true) == NATIVE_BUILD_RUNS);
    /* A macOS the rule does not cover: Steam does not mark the build, so neither does the hook. */
    GLUON_ASSERT(native_build_verdict(false, false) == NATIVE_BUILD_RUNS);
}

static void test_macho_adrp_clobber(void) {
    /* ADRP x0, 0x101000 -> MOVZ w0, #1 -> ADD x0, x0, #0x20 must NOT match 0x101020. */
    uint32_t clobber[4] = {0x90000080u, 0x52800020u, 0x91008000u, 0xd65f03c0u};
    uint8_t clobber_text[sizeof(clobber)];
    encode_insns(clobber, 4, clobber_text);
    uint64_t pcs[2];
    GLUON_ASSERT(macho_find_address_xrefs(clobber_text, sizeof(clobber_text), 0x1000, 0x11020, pcs, 2) == 0);
}

static void test_macho_prologue_skips_mid_sub_sp(void) {
    /* Mid-function `sub sp, sp, #0x10` without nearby `stp` must be skipped in favor of real prologue. */
    uint32_t pro[6] = {0xd10083ffu, 0xa9017bfdu, 0xd10043ffu, 0x52800020u, 0x910003e0u, 0xd65f03c0u};
    uint8_t pro_text[sizeof(pro)];
    encode_insns(pro, 6, pro_text);
    GLUON_ASSERT(macho_find_prologue_back(pro_text, sizeof(pro_text), 0x2000, 0x2010, 64) == 0x2000);
}

static void assert_missing_key_fails(const char *base_json, const char *key_to_remove) {
    char *copy = strdup(base_json);
    GLUON_ASSERT(copy != NULL);
    char pattern[128];
    snprintf(pattern, sizeof(pattern), "\"%s\":", key_to_remove);
    char *hit = strstr(copy, pattern);
    GLUON_ASSERT(hit != NULL);
    /* Replace the key name with an unknown key so the JSON stays syntactically valid. */
    memcpy(hit + 1, "x", 1);

    AnchorDB bad;
    char err[192];
    GLUON_ASSERT(!anchor_db_parse_json(copy, &bad, err, sizeof(err)));
    GLUON_ASSERT(strstr(err, key_to_remove) != NULL);
    free(copy);
}

/* The shipped anchor file with the list at key replaced by list_text: whether it parses, and the error. */
static bool parses_with_list(const char *key, const char *list_text, char *err, size_t err_cap) {
    char *json = read_shipped_anchor_file();
    GLUON_ASSERT(json != NULL);
    char pattern[128];
    snprintf(pattern, sizeof(pattern), "\"%s\":", key);
    char *hit = strstr(json, pattern);
    GLUON_ASSERT(hit != NULL);
    char *open = strchr(hit, '['), *close = open ? strchr(open, ']') : NULL;
    GLUON_ASSERT(open && close);
    size_t prefix = (size_t)(open - json), list = strlen(list_text), suffix = strlen(close + 1);
    char *copy = (char *)malloc(prefix + list + suffix + 1);
    GLUON_ASSERT(copy != NULL);
    memcpy(copy, json, prefix);
    memcpy(copy + prefix, list_text, list);
    memcpy(copy + prefix + list, close + 1, suffix + 1);
    AnchorDB db;
    bool ok = anchor_db_parse_json(copy, &db, err, err_cap);
    free(copy);
    free(json);
    return ok;
}

/* A string list holds one to NATIVE_BUILD_STRINGS_MAX strings, so the locator never gets an empty one. */
static void test_anchor_db_keeps_string_lists_within_their_bounds(void) {
    char err[192];
    GLUON_ASSERT(parses_with_list("build_strings", "[\"a\", \"b\", \"c\", \"d\"]", err, sizeof(err)));
    GLUON_ASSERT(!parses_with_list("build_strings", "[\"a\", \"b\", \"c\", \"d\", \"e\"]", err, sizeof(err)));
    GLUON_ASSERT(strstr(err, "too many entries") && strstr(err, "build_strings"));
    GLUON_ASSERT(!parses_with_list("tracking_strings", "[]", err, sizeof(err)));
    GLUON_ASSERT(strstr(err, "tracking_strings") != NULL);
}

static void assert_key_value_rejected(const char *base_json, const char *key, const char *bad_value_text) {
    char pattern[128];
    snprintf(pattern, sizeof(pattern), "\"%s\":", key);
    const char *hit = strstr(base_json, pattern);
    GLUON_ASSERT(hit != NULL);
    const char *val_start = hit + strlen(pattern);
    while (*val_start == ' ') val_start++;
    const char *val_end = val_start;
    while (*val_end && *val_end != ',' && *val_end != '}' && *val_end != '\n') val_end++;

    size_t prefix_len = (size_t)(val_start - base_json);
    size_t suffix_len = strlen(val_end);
    size_t vlen = strlen(bad_value_text);
    char *copy = (char *)malloc(prefix_len + vlen + suffix_len + 1);
    GLUON_ASSERT(copy != NULL);
    memcpy(copy, base_json, prefix_len);
    memcpy(copy + prefix_len, bad_value_text, vlen);
    memcpy(copy + prefix_len + vlen, val_end, suffix_len + 1);

    AnchorDB bad;
    char err[192];
    GLUON_ASSERT(!anchor_db_parse_json(copy, &bad, err, sizeof(err)));
    GLUON_ASSERT(strstr(err, key) != NULL);
    free(copy);
}

static void test_anchors_folder_holds_one_file_named_after_its_build(void) {
    char name[256];
    GLUON_ASSERT(shipped_anchor_files(name, sizeof(name)) == 1);
    AnchorDB db;
    load_shipped_anchors(&db);
    char expected[sizeof(db.steam_build) + sizeof(".json")];
    snprintf(expected, sizeof(expected), "%s.json", db.steam_build);
    GLUON_ASSERT(strcmp(name, expected) == 0);
}

static void test_anchor_db_valid_load(void) {
    char *json = read_shipped_anchor_file();
    GLUON_ASSERT(json != NULL);
    AnchorDB db;
    char err[192];
    GLUON_ASSERT(anchor_db_parse_json(json, &db, err, sizeof(err)));

    GLUON_ASSERT(db.schema_version == 6);
    GLUON_ASSERT(db.native_build_check.platform_string_count == 2 && db.native_build_check.build_string_count == 2);
    GLUON_ASSERT(strcmp(db.native_build_check.build_strings[0], "macosapplesilicon") == 0);
    GLUON_ASSERT(db.native_build_check.tracking_string_count == 2);
    char uuid_text[MACHO_UUID_TEXT_BYTES];
    macho_uuid_format(&db.steamclient_uuid, uuid_text);
    GLUON_ASSERT(strstr(json, uuid_text) != NULL && strstr(json, db.steam_build) != NULL);
    GLUON_ASSERT(strcmp(db.compat_enable.string, "CCompatManager::BIsCompatibilityToolEnabled") == 0);
    GLUON_ASSERT(db.compat_enable.prologue_scan_back == 256);
    GLUON_ASSERT(strcmp(db.compat_webui.tool_name_field, "sName") == 0);
    GLUON_ASSERT(strcmp(db.compat_webui.tool_display_name_field, "sDisplayName") == 0);
    GLUON_ASSERT(db.compat_webui.tool_validator_scan_back == 512);
    GLUON_ASSERT(db.compat_webui.tool_stride_scan_window == 64);
    GLUON_ASSERT(db.compat_webui.reply_msg_type == 147);
    GLUON_ASSERT(db.compat_webui.unverified_layout.hdr_flags_mask == 96);
    GLUON_ASSERT(db.terminate_fallback.kill_timeout_ms == 2000);
    GLUON_ASSERT(db.webpatch_anchor_count == 3);
    GLUON_ASSERT(db.webpatch_gate_scan_back == 160);
    GLUON_ASSERT(strcmp(db.webpatch_replacement, "(!0)") == 0);
    free(json);

    AnchorDB fb;
    GLUON_ASSERT(!anchor_db_load_reference("/nonexistent/anchors", &fb, err, sizeof(err)));
    GLUON_ASSERT(!fb.loaded);
}

static void test_anchor_db_missing_keys_and_arch(void) {
    char *json = read_shipped_anchor_file();
    GLUON_ASSERT(json != NULL);

    AnchorDB bad;
    char err[192];
    GLUON_ASSERT(!anchor_db_parse_json("{\"schema_version\":1,\"steam_build\":\"1000\"}", &bad, err, sizeof(err)));
    GLUON_ASSERT(!anchor_db_parse_json("{\"schema_version\":6,\"steam_build\":\"1000\"}", &bad, err, sizeof(err)));
    assert_missing_key_fails(json, "msg_body_vec_offset");
    assert_missing_key_fails(json, "platform_strings");
    assert_missing_key_fails(json, "tracking_strings");
    assert_missing_key_fails(json, "platform_caller_scan_back");
    assert_missing_key_fails(json, "build_caller_scan_back");
    assert_missing_key_fails(json, "hdr_flags_mask");
    assert_missing_key_fails(json, "vtable_dtor_slot");
    assert_missing_key_fails(json, "map_node_key_offset");
    assert_missing_key_fails(json, "specify_priority");
    assert_missing_key_fails(json, "vtable_dtor_slot");
    assert_missing_key_fails(json, "replacement");
    assert_missing_key_fails(json, "tool_name_field");
    assert_missing_key_fails(json, "tool_display_name_field");
    assert_missing_key_fails(json, "tool_validator_scan_back");
    assert_missing_key_fails(json, "tool_stride_scan_window");

    char *bad_arch = strdup(json);
    GLUON_ASSERT(bad_arch != NULL);
    char *arch_hit = strstr(bad_arch, "\"arch\": \"arm64\"");
    GLUON_ASSERT(arch_hit != NULL);
    memcpy(arch_hit, "\"arch\": \"amd64\"", 15);
    GLUON_ASSERT(!anchor_db_parse_json(bad_arch, &bad, err, sizeof(err)));
    GLUON_ASSERT(strcmp(err, "unsupported value for 'arch'") == 0);
    free(bad_arch);
    free(json);
}

static void test_anchor_db_error_messages_and_max_anchors(void) {
    char *json = read_shipped_anchor_file();
    GLUON_ASSERT(json != NULL);

    AnchorDB bad;
    char err[192];
    GLUON_ASSERT(!anchor_db_parse_json("{\"schema_version\":1,\"steam_build\":\"\"}", &bad, err, sizeof(err)));
    GLUON_ASSERT(strcmp(err, "invalid value for 'schema_version'") == 0);

    char *bad_val = strdup(json);
    GLUON_ASSERT(bad_val != NULL);
    char *scan_hit = strstr(bad_val, "\"prologue_scan_back\": 256");
    GLUON_ASSERT(scan_hit != NULL);
    memcpy(scan_hit, "\"prologue_scan_back\":   0", 25);
    GLUON_ASSERT(!anchor_db_parse_json(bad_val, &bad, err, sizeof(err)));
    GLUON_ASSERT(strcmp(err, "invalid value for 'anchors.compat_enable.prologue_scan_back'") == 0);
    free(bad_val);

    char *bad_syntax = strdup(json);
    GLUON_ASSERT(bad_syntax != NULL);
    char *ce_hit = strstr(bad_syntax, "\"compat_enable\": {");
    GLUON_ASSERT(ce_hit != NULL);
    char *brace_hit = strchr(ce_hit, '{');
    GLUON_ASSERT(brace_hit != NULL);
    brace_hit[1] = ':';
    GLUON_ASSERT(!anchor_db_parse_json(bad_syntax, &bad, err, sizeof(err)));
    GLUON_ASSERT(strcmp(err, "malformed object 'anchors.compat_enable'") == 0);
    free(bad_syntax);

    const char *wp_needle = "\"#Settings_SteamPlay_SteamPlay\"";
    const char *wp_hit = strstr(json, wp_needle);
    GLUON_ASSERT(wp_hit != NULL);
    size_t head_len = (size_t)(wp_hit - json) + strlen(wp_needle);
    size_t nine_cap = strlen(json) + 256;
    char *expanded = (char *)malloc(nine_cap);
    GLUON_ASSERT(expanded != NULL);
    memcpy(expanded, json, head_len);
    snprintf(expanded + head_len, nine_cap - head_len, ",\"#A4\",\"#A5\",\"#A6\",\"#A7\",\"#A8\",\"#A9\"%s",
             json + head_len);
    GLUON_ASSERT(!anchor_db_parse_json(expanded, &bad, err, sizeof(err)));
    GLUON_ASSERT(strstr(err, "webpatch.anchors") != NULL);
    free(expanded);
    free(json);
}

static void test_anchor_db_unverified_layout_bounds(void) {
    char *json = read_shipped_anchor_file();
    GLUON_ASSERT(json != NULL);

    assert_key_value_rejected(json, "req_msg_stack_size", "513");
    assert_key_value_rejected(json, "msg_type_offset", "93");
    assert_key_value_rejected(json, "msg_body_vec_offset", "92");
    /* offset 80 + 32 bytes overruns the 96-byte reply allocation. */
    assert_key_value_rejected(json, "msg_body_vec_bytes", "32");
    assert_key_value_rejected(json, "map_node_key_offset", "4096");
    assert_key_value_rejected(json, "vtable_type_name_slot", "16");
    assert_key_value_rejected(json, "vtable_serialize_slot", "2");

    free(json);
}

static void test_large_anchor_json(void) {
    char *base_json = read_shipped_anchor_file();
    GLUON_ASSERT(base_json != NULL);
    char *brace = strchr(base_json, '{');
    GLUON_ASSERT(brace != NULL);

    char tmp_dir[] = GLUON_TEST_TMP "/anchor-test.XXXXXX";
    GLUON_ASSERT(mkdtemp(tmp_dir) != NULL);
    char anchor_path[256];
    snprintf(anchor_path, sizeof(anchor_path), "%s/reference.json", tmp_dir);
    FILE *f = fopen(anchor_path, "w");
    GLUON_ASSERT(f != NULL);
    fprintf(f, "{\"padding\":\"");
    for (int i = 0; i < 10000; i++) fputc('a', f);
    fprintf(f, "\",%s\n", brace + 1);
    fclose(f);
    free(base_json);

    AnchorDB db;
    char err[192];
    GLUON_ASSERT(anchor_db_load_reference(tmp_dir, &db, err, sizeof(err)));
    GLUON_ASSERT(db.loaded);
    GLUON_ASSERT(db.compat_enable.prologue_scan_back == 256);

    unlink(anchor_path);
    rmdir(tmp_dir);
}

/* A synthetic steamclient: the strings of the shipped anchor file in __cstring and, in __text, the instruction
 * shapes each locator looks for, at known addresses. */
typedef struct {
    AnchorDB db;
    MachoImage image;
    uint8_t *text; /* the image's code, writable for tests that change an instruction */
    uint64_t compat_enable_vm, constructor_flag_vm, oslist_vm;
    uint64_t dispatch_vm, recvpkt_vm, broadcast_vm, specify_vm, async_send_vm, terminate_vm;
    uint64_t flag_load_vm, flag_spare_vm; /* the ldrb of the flag, and a nop after it */
    uint64_t tools_vec_add_vm;            /* the add that addresses m_vecCompatTools */
    uint64_t dispatch_reads_vm, map_call_vm, map_validator_vm;
    uint64_t tool_validator_vm, tool_decoy_vm,
        tool_loop_vm;       /* the element validator, a validator of sName only, the loop */
    uint64_t tool_spare_vm; /* a nop outside every function */
} SyntheticSteamclient;

enum {
    SYNTH_TEXT_VM = 0x10000,
    SYNTH_CSTRING_VM = 0x20000,
    SYNTH_DECOY_INDEX = 270,
    SYNTH_VALIDATOR_INDEX = 300,
    SYNTH_LOOP_INDEX = 330,
    SYNTH_SPARE_INDEX = 400,
    SYNTH_MAP_VALIDATOR_INDEX = 430
};

static void patch_insn(const SyntheticSteamclient *s, uint64_t vm, uint32_t insn) {
    put_u32_le(s->text + (vm - SYNTH_TEXT_VM), insn);
}

/* Points an adrp/add pair at vm at target, into register rd. */
static void patch_string_ref(const SyntheticSteamclient *s, uint64_t vm, uint8_t rd, uint64_t target) {
    patch_insn(s, vm, insn_adrp(rd, vm, target & ~0xfffULL));
    patch_insn(s, vm + 4, insn_add_imm(rd, rd, (uint32_t)(target & 0xfff)));
}

/* The tool vector's element validator with both field names, a decoy that names only the first, and the loop. */
static void build_tool_code(uint32_t *code, uint64_t name_str, uint64_t display_str, SyntheticSteamclient *s) {
    const uint64_t base = SYNTH_TEXT_VM;
    size_t validator = SYNTH_VALIDATOR_INDEX;
    memcpy(code + validator, k_tool_validator_insns, sizeof(k_tool_validator_insns));
    reencode_adrp_add(code, base, validator + TOOL_VALIDATOR_NAME_ADRP, name_str);
    reencode_adrp_add(code, base, validator + TOOL_VALIDATOR_DISPLAY_ADRP, display_str);
    s->tool_validator_vm = base + validator * 4;

    size_t decoy = SYNTH_DECOY_INDEX;
    memcpy(code + decoy, k_tool_validator_insns, 11 * sizeof(uint32_t));
    reencode_adrp_add(code, base, decoy + TOOL_VALIDATOR_NAME_ADRP, name_str);
    code[decoy + 11] = 0xd65f03c0u;
    s->tool_decoy_vm = base + decoy * 4;

    size_t loop = SYNTH_LOOP_INDEX;
    memcpy(code + loop, k_tool_loop_insns, sizeof(k_tool_loop_insns));
    code[loop + TOOL_LOOP_VALIDATOR_BL] = insn_bl(base + (loop + TOOL_LOOP_VALIDATOR_BL) * 4, s->tool_validator_vm);
    s->tool_loop_vm = base + loop * 4;
    s->tool_spare_vm = base + SYNTH_SPARE_INDEX * 4;
}

static void build_synthetic_steamclient(SyntheticSteamclient *s) {
    AnchorDB db;
    load_shipped_anchors(&db);

    /* __cstring at 0x20000, __text at 0x10000. */
    static uint8_t cstr[1024];
    memset(cstr, 0, sizeof(cstr));
    size_t coff = 1;
    const char *strs[] = {
        db.compat_enable.string,                 /* 0 */
        db.oslist_override.string,               /* 1 */
        db.compat_webui.dispatch_string,         /* 2 */
        db.compat_webui.recvpkt_string,          /* 3 */
        db.compat_webui.broadcast_string,        /* 4 */
        db.compat_webui.specify_string,          /* 5 */
        db.compat_webui.async_send_string,       /* 6 */
        db.compat_webui.serialize_body_string,   /* 7 */
        db.compat_webui.tools_vec_string,        /* 8 */
        db.compat_webui.mappings_map_string,     /* 9 */
        db.terminate_fallback.string,            /* 10 */
        db.compat_webui.tool_name_field,         /* 11 */
        db.compat_webui.tool_display_name_field, /* 12 */
    };
    uint64_t svm[13];
    for (size_t i = 0; i < 13; i++) {
        svm[i] = 0x20000 + coff;
        size_t slen = strlen(strs[i]) + 1;
        memcpy(cstr + coff, strs[i], slen);
        coff += slen;
    }

    uint32_t code[512];
    for (size_t i = 0; i < 512; i++) code[i] = 0xd503201fu; /* nop */
    const uint64_t base = SYNTH_TEXT_VM;
    size_t idx = 0;

    /* 1. CCompatManager ctor at 0x10000 (idx 0): bl + cmp w0,#0 + cset w8,eq + strb w8,[x19,#0x810] */
    code[idx++] = 0xd10103ffu; /* sub sp, sp, #0x40 */
    code[idx++] = 0xa9014ff4u; /* stp x20, x19, [sp, #0x10] */
    code[idx++] = 0x94000001u; /* bl +4 */
    code[idx++] = 0x7100001fu; /* cmp w0, #0 */
    uint64_t expected_cset_vm = base + idx * 4;
    code[idx++] = 0x1a9f17e8u; /* cset w8, eq */
    code[idx++] = 0x39204268u; /* strb w8, [x19, #0x810] */
    code[idx++] = 0xd65f03c0u; /* ret */

    /* Helper target stubs at idx 10..15 */
    uint64_t stub_fn = base + 12 * 4;
    code[12] = 0xd10083ffu;
    code[13] = 0xa9017bfdu;
    code[14] = 0xd65f03c0u;
    idx = 20;

    /* 2. GetOSListOverrideForApp at idx 20 (0x10050) */
    uint64_t oslist_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[1]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[1] & 0xfff));
    idx++;
    code[idx++] = 0xd65f03c0u;

    /* 3. BIsCompatibilityToolEnabled at idx 30 (0x10078) */
    uint64_t compat_enable_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[0]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[0] & 0xfff));
    idx++;
    uint64_t flag_load_vm = base + idx * 4;
    code[idx++] = 0x39604268u; /* ldrb w8, [x19, #0x810] */
    uint64_t flag_spare_vm = base + idx * 4;
    code[idx++] = 0xd503201fu; /* nop: room for a second load in a test */
    code[idx] = insn_bl(base + idx * 4, oslist_vm);
    idx++;
    code[idx++] = 0xd65f03c0u;

    /* 4. BDispatchMessage at idx 50 */
    uint64_t dispatch_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[2]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[2] & 0xfff));
    idx++;
    for (int k = 0; k < 4; k++) {
        code[idx++] = insn_add_imm(0, 31, 0x20);
        code[idx] = insn_bl(base + idx * 4, stub_fn + k * 4);
        idx++;
    }
    code[idx++] = 0x52801261u; /* mov w1, #147 */
    code[idx] = insn_bl(base + idx * 4, stub_fn);
    idx++;
    code[idx++] = 0x52800c00u; /* mov w0, #96 */
    code[idx] = insn_bl(base + idx * 4, stub_fn);
    idx++;
    size_t dispatch_reads = idx;
    memcpy(code + idx, k_dispatch_read_insns, sizeof(k_dispatch_read_insns));
    code[idx + DISPATCH_LOOKUP_BL] = insn_bl(base + (idx + DISPATCH_LOOKUP_BL) * 4, stub_fn);
    idx += sizeof(k_dispatch_read_insns) / sizeof(k_dispatch_read_insns[0]);
    code[idx++] = 0xd65f03c0u;

    /* 5. RecvPkt, Broadcast, Specify, AsyncSend */
    uint64_t recvpkt_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[3]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[3] & 0xfff));
    idx++;
    code[idx++] = 0xd65f03c0u;

    uint64_t broadcast_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[4]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[4] & 0xfff));
    idx++;
    code[idx++] = 0xd65f03c0u;

    uint64_t specify_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[5]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[5] & 0xfff));
    idx++;
    code[idx++] = 0xd65f03c0u;

    uint64_t async_send_vm = base + idx * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[6]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[6] & 0xfff));
    idx++;
    code[idx++] = 0xd65f03c0u;

    /* 6. SerializeBody (add x0, x19, #0x50 -> bl) + Validate field offsets */
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx++] = insn_add_imm(0, 19, 0x50);
    code[idx] = insn_bl(base + idx * 4, stub_fn);
    idx++;
    code[idx] = insn_adrp(0, base + idx * 4, svm[7]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[7] & 0xfff));
    idx++;
    code[idx] = insn_adrp(0, base + idx * 4, svm[8]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[8] & 0xfff));
    idx++;
    uint64_t tools_vec_add_vm = base + idx * 4;
    code[idx++] = insn_add_imm(0, 19, 800);
    code[idx] = insn_adrp(0, base + idx * 4, svm[9]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[9] & 0xfff));
    idx++;
    code[idx++] = insn_add_imm(0, 19, 1016);
    uint64_t map_call_vm = base + idx * 4;
    code[idx] = insn_bl(map_call_vm, base + SYNTH_MAP_VALIDATOR_INDEX * 4);
    idx++;
    code[idx++] = 0xd65f03c0u;
    memcpy(code + SYNTH_MAP_VALIDATOR_INDEX, k_map_validator_insns, sizeof(k_map_validator_insns));
    code[SYNTH_MAP_VALIDATOR_INDEX + MAP_VALIDATOR_ELEMENT_BL] =
        insn_bl(base + (SYNTH_MAP_VALIDATOR_INDEX + MAP_VALIDATOR_ELEMENT_BL) * 4, stub_fn);

    /* 7. Terminate: step_func -> bl action_fn -> mov w8,#2000 -> b term_fn */
    uint64_t term_vm = base + (idx + 20) * 4;
    uint64_t action_vm = base + (idx + 10) * 4;
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx] = insn_adrp(0, base + idx * 4, svm[10]);
    idx++;
    code[idx] = insn_add_imm(0, 0, (uint32_t)(svm[10] & 0xfff));
    idx++;
    code[idx] = insn_bl(base + idx * 4, action_vm);
    idx++;
    code[idx++] = 0xd65f03c0u;

    idx = (size_t)((action_vm - base) / 4);
    code[idx++] = 0x5280fa08u; /* mov w8, #2000 */
    code[idx] = insn_b(base + idx * 4, term_vm);
    idx++;
    code[idx++] = 0xd65f03c0u;

    idx = (size_t)((term_vm - base) / 4);
    code[idx++] = 0xd10103ffu;
    code[idx++] = 0xa9014ff4u;
    code[idx++] = 0xd65f03c0u;

    SyntheticSteamclient tools;
    build_tool_code(code, svm[11], svm[12], &tools);

    static uint8_t text_buf[sizeof(code)];
    encode_insns(code, sizeof(code) / 4, text_buf);
    *s = (SyntheticSteamclient){
        .db = db,
        .image = {.text = text_buf,
                  .text_size = sizeof(text_buf),
                  .text_vmaddr = base,
                  .cstring = cstr,
                  .cstring_size = sizeof(cstr),
                  .cstring_vmaddr = 0x20000},
        .text = text_buf,
        .flag_load_vm = flag_load_vm,
        .flag_spare_vm = flag_spare_vm,
        .tools_vec_add_vm = tools_vec_add_vm,
        .dispatch_reads_vm = base + dispatch_reads * 4,
        .map_call_vm = map_call_vm,
        .map_validator_vm = base + SYNTH_MAP_VALIDATOR_INDEX * 4,
        .tool_validator_vm = tools.tool_validator_vm,
        .tool_decoy_vm = tools.tool_decoy_vm,
        .tool_loop_vm = tools.tool_loop_vm,
        .tool_spare_vm = tools.tool_spare_vm,
        .compat_enable_vm = compat_enable_vm,
        .constructor_flag_vm = expected_cset_vm,
        .oslist_vm = oslist_vm,
        .dispatch_vm = dispatch_vm,
        .recvpkt_vm = recvpkt_vm,
        .broadcast_vm = broadcast_vm,
        .specify_vm = specify_vm,
        .async_send_vm = async_send_vm,
        .terminate_vm = term_vm,
    };
}

static bool failed_with(const char *failure, const char *reason) {
    return failure != NULL && strcmp(failure, reason) == 0;
}

static void test_locate_compat_enable_finds_function_flag_and_constructor(void) {
    SyntheticSteamclient s;
    build_synthetic_steamclient(&s);
    CompatEnableLoc loc;
    GLUON_ASSERT(steamclient_locate_compat_enable(&s.image, &s.db.compat_enable, &loc) == NULL);
    GLUON_ASSERT(loc.func_vm == s.compat_enable_vm);
    /* The flag's offset is the one the function loads, not a value from the anchor file. */
    GLUON_ASSERT(loc.flag_offset == 2064);
    GLUON_ASSERT(loc.ctor_cset_vm == s.constructor_flag_vm && loc.ctor_cset_reg == 8);
}

static void test_locate_compat_enable_rejects_a_flag_load_that_is_missing_or_ambiguous(void) {
    SyntheticSteamclient s;
    CompatEnableLoc loc;

    build_synthetic_steamclient(&s);
    patch_insn(&s, s.flag_load_vm, 0xd503201fu);
    GLUON_ASSERT(
        failed_with(steamclient_locate_compat_enable(&s.image, &s.db.compat_enable, &loc), "flag load not found"));
    GLUON_ASSERT(loc.func_vm == 0 && loc.flag_offset == 0);

    /* A load of another field from another callee-saved register is a second candidate. */
    build_synthetic_steamclient(&s);
    patch_insn(&s, s.flag_spare_vm, insn_ldrb(9, 20, 0x818));
    GLUON_ASSERT(
        failed_with(steamclient_locate_compat_enable(&s.image, &s.db.compat_enable, &loc), "flag load is ambiguous"));

    /* The same offset read twice is still one field; loads from other registers are not the flag. */
    build_synthetic_steamclient(&s);
    patch_insn(&s, s.flag_spare_vm, insn_ldrb(9, 20, 0x810));
    GLUON_ASSERT(steamclient_locate_compat_enable(&s.image, &s.db.compat_enable, &loc) == NULL);
    GLUON_ASSERT(loc.flag_offset == 2064);
    patch_insn(&s, s.flag_spare_vm, insn_ldrb(9, 8, 0x818));
    GLUON_ASSERT(steamclient_locate_compat_enable(&s.image, &s.db.compat_enable, &loc) == NULL);
    GLUON_ASSERT(loc.flag_offset == 2064);
}

static void test_locate_oslist_override_requires_call_from_compat_enable(void) {
    SyntheticSteamclient s;
    build_synthetic_steamclient(&s);
    OslistOverrideLoc loc;
    GLUON_ASSERT(steamclient_locate_oslist_override(&s.image, &s.db.oslist_override, s.compat_enable_vm, &loc) == NULL);
    GLUON_ASSERT(loc.func_vm == s.oslist_vm);
    GLUON_ASSERT(failed_with(steamclient_locate_oslist_override(&s.image, &s.db.oslist_override, 0, &loc),
                             "caller check failed"));
}

static void test_locate_compat_webui_finds_routes_and_offsets(void) {
    SyntheticSteamclient s;
    build_synthetic_steamclient(&s);
    CompatWebuiLoc loc;
    GLUON_ASSERT(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc) == NULL);
    GLUON_ASSERT(loc.dispatch_vm == s.dispatch_vm && loc.recvpkt_vm == s.recvpkt_vm);
    GLUON_ASSERT(loc.broadcast_vm == s.broadcast_vm && loc.specify_vm == s.specify_vm);
    GLUON_ASSERT(loc.async_send_vm == s.async_send_vm);
    /* Found by the reply type, the reply size and the body vector offset the anchor file states. */
    GLUON_ASSERT(loc.msg_ctor_reply_vm != 0 && loc.op_new_vm != 0 && loc.vec_set_count_vm != 0);
    /* Read from the code that names each field and from the validator of the tool entries and its loop. */
    GLUON_ASSERT(loc.tools_vec_offset == 800 && loc.mappings_map_offset == 1016);
    GLUON_ASSERT(loc.tool_entry_stride == 320 && loc.tool_name_offset == 72 && loc.tool_display_name_offset == 88);
}

static void test_locate_compat_webui_reads_the_message_and_container_layouts(void) {
    SyntheticSteamclient s;
    build_synthetic_steamclient(&s);
    CompatWebuiLoc loc;
    GLUON_ASSERT(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc) == NULL);
    /* From the dispatcher: the request's invalid flag and header, and the target name it looks the handler up by. */
    GLUON_ASSERT(loc.req_invalid_offset == 27 && loc.msg_header_offset == 48);
    GLUON_ASSERT(loc.hdr_target_name_offset == 64 && loc.cpp_string_sso_flag_offset == 23);
    /* From the validator of the tool vector and its loop, and from the validator of the mapping map. */
    GLUON_ASSERT(loc.tools_vec_elems_offset == 0 && loc.tools_vec_count_offset == 16);
    GLUON_ASSERT(loc.map_nodes_offset == 48 && loc.map_count_offset == 72);
    GLUON_ASSERT(loc.map_node_stride == 24 && loc.map_node_val_offset == 8);

    /* The values are the code's: other encodings give other values. */
    patch_insn(&s, s.tool_loop_vm + TOOL_LOOP_ELEMS_LOAD * 4, insn_ldr(true, 8, 20, 8));
    GLUON_ASSERT(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc) == NULL);
    GLUON_ASSERT(loc.tools_vec_elems_offset == 8);
}

/* Replaces the instruction index of the code at vm, expects compat_webui to fail for reason, and restores the image. */
static void expect_webui_failure(SyntheticSteamclient *s, uint64_t vm, size_t index, uint32_t insn,
                                 const char *reason) {
    patch_insn(s, vm + index * 4, insn);
    CompatWebuiLoc loc;
    GLUON_ASSERT(failed_with(steamclient_locate_compat_webui(&s->image, &s->db.compat_webui, &loc), reason));
    build_synthetic_steamclient(s);
}

static void test_locate_compat_webui_rejects_message_layouts_it_cannot_read(void) {
    const uint32_t nop = 0xd503201fu;
    SyntheticSteamclient s;
    build_synthetic_steamclient(&s);
    const uint64_t vm = s.dispatch_reads_vm;

    /* No test of the invalid flag, no load of the header from the request, or no lookup by the name. */
    expect_webui_failure(&s, vm, DISPATCH_INVALID_TBNZ, nop, "request layout not found");
    expect_webui_failure(&s, vm, DISPATCH_HEADER_LOAD, nop, "request layout not found");
    expect_webui_failure(&s, vm, DISPATCH_LOOKUP_ARG, nop, "request layout not found");
    /* Two strings that keep their short flag in different bytes. */
    expect_webui_failure(&s, vm, DISPATCH_OTHER_SSO, 0x39c05828u /* ldrsb w8, [x1, #0x16] */,
                         "request layout is ambiguous");
    /* A header beyond the request object. */
    expect_webui_failure(&s, vm, DISPATCH_HEADER_LOAD, insn_ldr(true, 20, 31, 32 + 288),
                         "request layout is inconsistent");
}

static void test_locate_compat_webui_rejects_containers_it_cannot_read(void) {
    const uint32_t nop = 0xd503201fu;
    SyntheticSteamclient s;
    build_synthetic_steamclient(&s);

    expect_webui_failure(&s, s.tool_loop_vm, TOOL_LOOP_ELEMS_LOAD, nop, "tool vector layout not found");
    expect_webui_failure(&s, s.tool_loop_vm, TOOL_LOOP_COUNT_LOAD, nop, "tool vector layout not found");
    /* A second count at another offset. */
    expect_webui_failure(&s, s.tool_loop_vm, TOOL_LOOP_INDEX_ZERO, insn_ldr(false, 9, 20, 0x14),
                         "tool vector layout is ambiguous");

    expect_webui_failure(&s, s.map_call_vm, 0, nop, "mapping validator not found");
    expect_webui_failure(&s, s.map_validator_vm, MAP_VALIDATOR_NODES_LOAD, nop, "mapping layout not found");
    expect_webui_failure(&s, s.map_validator_vm, MAP_VALIDATOR_COUNT_RELOAD, insn_ldr(false, 8, 20, 0x4c),
                         "mapping layout is ambiguous");
    /* A value that does not fit in the node, and a key (from the anchor file) that does not. */
    expect_webui_failure(&s, s.map_validator_vm, MAP_VALIDATOR_STRIDE_ADD, insn_add_imm(23, 23, 12),
                         "mapping layout is inconsistent");
    s.db.compat_webui.unverified_layout.map_node_key_offset = 24;
    CompatWebuiLoc loc;
    GLUON_ASSERT(failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc),
                             "mapping layout is inconsistent"));
}

static void test_locate_compat_webui_rejects_fields_it_cannot_read(void) {
    SyntheticSteamclient s;
    CompatWebuiLoc loc;

    build_synthetic_steamclient(&s);
    patch_insn(&s, s.tools_vec_add_vm, 0xd503201fu);
    GLUON_ASSERT(
        failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc), "field offset not found"));
}

static void test_locate_compat_webui_finds_the_validator_that_names_both_fields(void) {
    SyntheticSteamclient s;
    CompatWebuiLoc loc;

    /* A validator that names only one of the two fields is not the element validator (sName has one before it). */
    build_synthetic_steamclient(&s);
    snprintf(s.db.compat_webui.tool_display_name_field, sizeof(s.db.compat_webui.tool_display_name_field), "%s",
             s.db.compat_webui.tools_vec_string);
    GLUON_ASSERT(
        failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc), "tool validator not found"));

    /* Two validators that name both fields cannot be told apart. */
    build_synthetic_steamclient(&s);
    uint64_t display = macho_image_find_string(&s.image, s.db.compat_webui.tool_display_name_field);
    patch_string_ref(&s, s.tool_decoy_vm + 11 * 4, 3, display);
    patch_insn(&s, s.tool_decoy_vm + 13 * 4, 0xd65f03c0u);
    GLUON_ASSERT(failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc),
                             "tool validator is ambiguous"));
}

static void test_locate_compat_webui_rejects_tool_layouts_it_cannot_read(void) {
    SyntheticSteamclient s;
    CompatWebuiLoc loc;
    const uint64_t name_add = 10 * 4, stride_add = 9 * 4, index_add = 7 * 4;

    build_synthetic_steamclient(&s);
    patch_insn(&s, s.tool_validator_vm + name_add, 0xd503201fu);
    GLUON_ASSERT(failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc),
                             "tool field offset not found"));

    /* A field that does not fit in the entry. */
    build_synthetic_steamclient(&s);
    patch_insn(&s, s.tool_validator_vm + name_add, insn_add_imm(2, 20, 0x140));
    GLUON_ASSERT(failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc),
                             "tool entry layout is inconsistent"));

    /* The loop that calls the validator is missing, or there are two of them. */
    build_synthetic_steamclient(&s);
    patch_insn(&s, s.tool_loop_vm + TOOL_LOOP_VALIDATOR_BL * 4, 0xd503201fu);
    GLUON_ASSERT(failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc),
                             "tool validator call not found"));
    build_synthetic_steamclient(&s);
    patch_insn(&s, s.tool_spare_vm, insn_bl(s.tool_spare_vm, s.tool_validator_vm));
    GLUON_ASSERT(failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc),
                             "tool validator call is ambiguous"));

    /* No step of the offset register, or two different ones. */
    build_synthetic_steamclient(&s);
    patch_insn(&s, s.tool_loop_vm + stride_add, 0xd503201fu);
    GLUON_ASSERT(
        failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc), "tool stride not found"));
    build_synthetic_steamclient(&s);
    patch_insn(&s, s.tool_loop_vm + index_add, insn_add_imm(22, 22, 0x150));
    GLUON_ASSERT(
        failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc), "tool stride is ambiguous"));

    /* A loop that does not form the element's address from an offset register. */
    build_synthetic_steamclient(&s);
    patch_insn(&s, s.tool_loop_vm + 3 * 4, 0xd503201fu);
    GLUON_ASSERT(failed_with(steamclient_locate_compat_webui(&s.image, &s.db.compat_webui, &loc),
                             "tool element address not found"));
}

static void test_locate_terminate_finds_kill_function(void) {
    SyntheticSteamclient s;
    build_synthetic_steamclient(&s);
    TerminateLoc loc;
    GLUON_ASSERT(steamclient_locate_terminate(&s.image, &s.db.terminate_fallback, &loc) == NULL);
    GLUON_ASSERT(loc.func_vm == s.terminate_vm);
}

/* ceg_extract and native_build_check have fixtures of their own. */
static void test_locate_all_fills_the_features_of_the_synthetic_steamclient(void) {
    SyntheticSteamclient s;
    build_synthetic_steamclient(&s);
    SteamclientCtx ctx;
    steamclient_locate_all(&s.image, &s.db, &ctx);
    GLUON_ASSERT(!ctx.compat_enable.failure && !ctx.oslist_override.failure && !ctx.compat_webui.failure &&
                 !ctx.terminate.failure);

    /* The Compatibility page's locator finding nothing takes nothing else with it. */
    snprintf(s.db.compat_webui.dispatch_string, sizeof(s.db.compat_webui.dispatch_string), "not in the binary");
    steamclient_locate_all(&s.image, &s.db, &ctx);
    GLUON_ASSERT(ctx.compat_webui.failure != NULL);
    GLUON_ASSERT(!ctx.compat_enable.failure && !ctx.oslist_override.failure && !ctx.terminate.failure);
}

/* A value the anchor file states must match the code; a mismatch means a different Steam build. */
static void test_locate_rejects_code_that_differs_from_the_anchor_file(void) {
    SyntheticSteamclient s;
    build_synthetic_steamclient(&s);
    TerminateLoc terminate;
    s.db.terminate_fallback.kill_timeout_ms = 5000;
    GLUON_ASSERT(steamclient_locate_terminate(&s.image, &s.db.terminate_fallback, &terminate) != NULL);
}

/* steamclient's invalid-platform tracking, platform check and build check, as build 1797451042 has them (fixture), in a
 * synthetic image whose strings come from the shipped anchor file. */
typedef struct {
    NativeBuildCheckAnchor anchor;
    MachoImage image;
    uint32_t code[512];
    uint8_t text[512 * 4];
    uint8_t cstr[512];
    uint8_t function_starts[64];
    uint64_t oslist_str, osarch_str, macos64_str, apple_silicon_str, decoy_str;
} NativeImage;

enum {
    NATIVE_TEXT_VM = 0x10000,
    NATIVE_CSTRING_VM = 0x20000,
    NATIVE_SLOT_VM = 0x30e98,
    NATIVE_PLATFORM_INDEX = 40,
    NATIVE_BUILD_INDEX = 100,
    NATIVE_SPARE_INDEX = 160, /* room for another function a test adds */
    NATIVE_CALLER_INDEX = 170,
    NATIVE_WAIT_INDEX = 200,
    NATIVE_FIND_INDEX = 202,
    NATIVE_HELPER_INDEX = 204,
    NATIVE_COMPAT_INDEX = 206,  /* the guard's comparison */
    NATIVE_REBUILD_INDEX = 240, /* the second tracking function */
    NATIVE_EXTRA_INDEX = 256,   /* room for the many calls or references a limit test adds */
    NATIVE_INSNS = 512,
};

static uint64_t native_vm(size_t index) {
    return NATIVE_TEXT_VM + index * 4;
}

static void native_call(NativeImage *n, size_t at, size_t callee) {
    n->code[at] = insn_bl(native_vm(at), native_vm(callee));
}

static uint64_t native_add_string(NativeImage *n, size_t *offset, const char *text) {
    uint64_t vm = NATIVE_CSTRING_VM + *offset;
    size_t len = strlen(text) + 1;
    memcpy(n->cstr + *offset, text, len);
    *offset += len;
    return vm;
}

static void native_encode(NativeImage *n) {
    encode_insns(n->code, sizeof(n->code) / 4, n->text);
}

/* The image's function starts (LC_FUNCTION_STARTS), at these instruction indexes in increasing order. */
static void native_set_function_starts(NativeImage *n, const size_t *starts, size_t count) {
    size_t at = 0;
    uint64_t previous = NATIVE_TEXT_VM - 0x1000; /* the __TEXT segment starts with the header, before the code */
    for (size_t i = 0; i < count; i++) {
        uint64_t delta = native_vm(starts[i]) - previous;
        previous = native_vm(starts[i]);
        do {
            uint8_t byte = delta & 0x7fu;
            delta >>= 7;
            n->function_starts[at++] = byte | (delta ? 0x80u : 0);
        } while (delta);
    }
    n->function_starts[at++] = 0;
    n->image.function_starts = n->function_starts;
    n->image.function_starts_size = at;
    n->image.image_vmaddr = NATIVE_TEXT_VM - 0x1000;
}

/* The functions of the image: the tracking, the platform check, the build check, the spare function, the function
 * Steam's app state caller lies in, the callees, the second tracking function. */
static const size_t k_native_function_starts[] = {0,
                                                  NATIVE_PLATFORM_INDEX,
                                                  NATIVE_BUILD_INDEX,
                                                  NATIVE_SPARE_INDEX,
                                                  NATIVE_CALLER_INDEX - 2,
                                                  NATIVE_WAIT_INDEX,
                                                  NATIVE_FIND_INDEX,
                                                  NATIVE_HELPER_INDEX,
                                                  NATIVE_COMPAT_INDEX,
                                                  NATIVE_REBUILD_INDEX};

static void build_native_image(NativeImage *n) {
    AnchorDB db;
    load_shipped_anchors(&db);
    memset(n, 0, sizeof(*n));
    n->anchor = db.native_build_check;

    size_t offset = 1;
    uint64_t tracking_str = native_add_string(n, &offset, n->anchor.tracking_strings[0]);
    uint64_t rebuild_str = native_add_string(n, &offset, n->anchor.tracking_strings[1]);
    n->oslist_str = native_add_string(n, &offset, n->anchor.platform_strings[0]);
    n->osarch_str = native_add_string(n, &offset, n->anchor.platform_strings[1]);
    n->apple_silicon_str = native_add_string(n, &offset, n->anchor.build_strings[0]);
    n->macos64_str = native_add_string(n, &offset, n->anchor.build_strings[1]);
    n->decoy_str = native_add_string(n, &offset, "decoy");

    for (size_t i = 0; i < NATIVE_INSNS; i++) n->code[i] = 0xd503201fu; /* nop */
    n->code[NATIVE_WAIT_INDEX] = n->code[NATIVE_FIND_INDEX] = n->code[NATIVE_HELPER_INDEX] = 0xd65f03c0u;
    n->code[NATIVE_COMPAT_INDEX] = 0xd65f03c0u;

    memcpy(n->code, k_native_tracking_insns, sizeof(k_native_tracking_insns));
    reencode_adrp_add(n->code, NATIVE_TEXT_VM, NATIVE_TRACKING_STRING_ADRP, tracking_str);
    native_call(n, NATIVE_TRACKING_PROFILER_BL, NATIVE_HELPER_INDEX);
    native_call(n, NATIVE_TRACKING_SET_BL, NATIVE_HELPER_INDEX);
    native_call(n, NATIVE_TRACKING_CHECK_BL, NATIVE_PLATFORM_INDEX);

    /* The second tracking function: it names itself, then asks the macOS-build question too. */
    const size_t r = NATIVE_REBUILD_INDEX;
    n->code[r] = 0xd10103ffu;     /* sub sp, sp, #0x40 */
    n->code[r + 1] = 0xa9037bfdu; /* stp x29, x30, [sp, #0x30] */
    n->code[r + 2] = insn_adrp(0, native_vm(r + 2), rebuild_str & ~0xfffULL);
    n->code[r + 3] = insn_add_imm(0, 0, (uint32_t)(rebuild_str & 0xfff));
    n->code[r + 4] = 0x52800022u; /* mov w2, #1 */
    native_call(n, r + 5, NATIVE_PLATFORM_INDEX);
    n->code[r + 6] = 0xd65f03c0u;

    const size_t p = NATIVE_PLATFORM_INDEX;
    memcpy(n->code + p, k_native_platform_insns, sizeof(k_native_platform_insns));
    reencode_adrp_add(n->code, NATIVE_TEXT_VM, p + NATIVE_PLATFORM_SLOT_ADRP, NATIVE_SLOT_VM);
    reencode_adrp_add(n->code, NATIVE_TEXT_VM, p + NATIVE_PLATFORM_OSLIST_ADRP, n->oslist_str);
    reencode_adrp_add(n->code, NATIVE_TEXT_VM, p + NATIVE_PLATFORM_OTHER_ADRP, n->decoy_str);
    reencode_adrp_add(n->code, NATIVE_TEXT_VM, p + NATIVE_PLATFORM_OSARCH_ADRP, n->osarch_str);
    native_call(n, p + NATIVE_PLATFORM_WAIT_BL, NATIVE_WAIT_INDEX);
    native_call(n, p + NATIVE_PLATFORM_FIND_BL, NATIVE_FIND_INDEX);
    for (size_t i = 0; i < sizeof(k_native_platform_other_bls) / sizeof(k_native_platform_other_bls[0]); i++) {
        native_call(n, p + k_native_platform_other_bls[i], NATIVE_HELPER_INDEX);
    }

    const size_t b = NATIVE_BUILD_INDEX;
    memcpy(n->code + b, k_native_build_insns, sizeof(k_native_build_insns));
    reencode_adrp_add(n->code, NATIVE_TEXT_VM, b + NATIVE_BUILD_OTHER_ADRP, n->decoy_str);
    reencode_adrp_add(n->code, NATIVE_TEXT_VM, b + NATIVE_BUILD_MACOS64_ADRP, n->macos64_str);
    reencode_adrp_add(n->code, NATIVE_TEXT_VM, b + NATIVE_BUILD_APPLE_SILICON_ADRP, n->apple_silicon_str);
    for (size_t i = 0; i < sizeof(k_native_build_bls) / sizeof(k_native_build_bls[0]); i++) {
        native_call(n, b + k_native_build_bls[i], NATIVE_HELPER_INDEX);
    }

    const size_t c = NATIVE_CALLER_INDEX;
    memcpy(n->code + c, k_native_caller_insns, sizeof(k_native_caller_insns));
    reencode_adrp_add(n->code, NATIVE_TEXT_VM, c + NATIVE_CALLER_OTHER_ADRP, n->decoy_str);
    native_call(n, c + NATIVE_CALLER_FIND_BL, NATIVE_FIND_INDEX);
    native_call(n, c + NATIVE_CALLER_PLATFORM_BL, NATIVE_PLATFORM_INDEX);
    native_call(n, c + NATIVE_CALLER_BUILD_BL, NATIVE_BUILD_INDEX);
    native_call(n, c + NATIVE_CALLER_OS_TYPE_BL, NATIVE_HELPER_INDEX);
    native_call(n, c + NATIVE_CALLER_OS_COMPAT_BL, NATIVE_COMPAT_INDEX);
    for (size_t i = 0; i < sizeof(k_native_caller_other_bls) / sizeof(k_native_caller_other_bls[0]); i++) {
        native_call(n, c + k_native_caller_other_bls[i], NATIVE_HELPER_INDEX);
    }

    native_encode(n);
    n->image = (MachoImage){.text = n->text,
                            .text_size = sizeof(n->text),
                            .text_vmaddr = NATIVE_TEXT_VM,
                            .cstring = n->cstr,
                            .cstring_size = sizeof(n->cstr),
                            .cstring_vmaddr = NATIVE_CSTRING_VM};
    native_set_function_starts(n, k_native_function_starts,
                               sizeof(k_native_function_starts) / sizeof(k_native_function_starts[0]));
}

/* A function at the spare index that names the given strings (second_str may be 0). */
static void native_add_function(NativeImage *n, uint64_t first_str, uint64_t second_str) {
    const size_t f = NATIVE_SPARE_INDEX;
    n->code[f] = 0xd10103ffu;     /* sub sp, sp, #0x40 */
    n->code[f + 1] = 0xa9014ff4u; /* stp x20, x19, [sp, #0x10] */
    n->code[f + 2] = insn_adrp(1, native_vm(f + 2), first_str & ~0xfffULL);
    n->code[f + 3] = insn_add_imm(1, 1, (uint32_t)(first_str & 0xfff));
    if (second_str) {
        n->code[f + 4] = insn_adrp(1, native_vm(f + 4), second_str & ~0xfffULL);
        n->code[f + 5] = insn_add_imm(1, 1, (uint32_t)(second_str & 0xfff));
    }
    n->code[f + 6] = 0xd65f03c0u;
    native_encode(n);
}

/* That function, called from the tracking in place of its set call. */
static void native_add_callee(NativeImage *n, uint64_t first_str, uint64_t second_str) {
    native_add_function(n, first_str, second_str);
    native_call(n, NATIVE_TRACKING_SET_BL, NATIVE_SPARE_INDEX);
    native_encode(n);
}

static const char *locate_native(NativeImage *n, NativeBuildCheckLoc *loc) {
    return steamclient_locate_native_build_check(&n->image, &n->anchor, loc);
}

static void test_locate_native_build_check_finds_both_checks_and_the_app_lookup(void) {
    static NativeImage n;
    build_native_image(&n);
    NativeBuildCheckLoc loc;
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    GLUON_ASSERT(loc.platform_check_vm == native_vm(NATIVE_PLATFORM_INDEX));
    GLUON_ASSERT(loc.build_check_vm == native_vm(NATIVE_BUILD_INDEX));
    /* The lookup is read from the platform check's code, not from the anchor file. */
    GLUON_ASSERT(loc.app_cache_slot_vm == NATIVE_SLOT_VM && loc.app_list_offset == 0x1690);
    GLUON_ASSERT(loc.app_cache_wait_vm == native_vm(NATIVE_WAIT_INDEX));
    GLUON_ASSERT(loc.app_list_find_vm == native_vm(NATIVE_FIND_INDEX));
}

static void test_locate_native_build_check_needs_one_callee_that_reads_every_platform_string(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;

    /* Another callee that reads only one of the strings is not a candidate. */
    build_native_image(&n);
    native_add_callee(&n, n.oslist_str, 0);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    GLUON_ASSERT(loc.platform_check_vm == native_vm(NATIVE_PLATFORM_INDEX));

    build_native_image(&n);
    native_add_callee(&n, n.oslist_str, n.osarch_str);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check is ambiguous"));
    GLUON_ASSERT(loc.platform_check_vm == 0 && loc.app_cache_slot_vm == 0);

    build_native_image(&n);
    n.code[NATIVE_PLATFORM_INDEX + NATIVE_PLATFORM_OSARCH_ADRP + 1] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check not found"));
}

static void test_locate_native_build_check_rejects_an_app_lookup_it_cannot_read(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t p = NATIVE_PLATFORM_INDEX;

    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_SLOT_ADRP + 2] = 0xd503201fu; /* the ldr of the slot */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app cache load not found"));

    /* Without the list's offset in a register, the calls do not take the list. */
    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_SLOT_ADRP + 3] = 0xd503201fu; /* mov w23, #0x1690 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup calls not found"));

    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_FIND_BL - 2] = 0xd503201fu; /* add x0, x19, x23 before find */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup calls not found"));

    /* The two calls taking the list at different offsets. */
    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_FIND_BL - 2] = 0x91004260u; /* add x0, x19, #0x10 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app list offset is ambiguous"));

    /* find without the app id the check was called with. */
    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_FIND_BL - 1] = 0xd503201fu; /* mov x1, x22 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup does not pass the app id"));
}

static void test_locate_native_build_check_reads_the_app_lookup_in_other_shapes(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t p = NATIVE_PLATFORM_INDEX;

    /* The list's operands the other way around. */
    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_FIND_BL - 2] = 0x8b1302e0u; /* add x0, x23, x19 */
    native_encode(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    GLUON_ASSERT(loc.app_list_offset == 0x1690);

    /* Another global loaded first (a stack guard, a counter): the slot is the one the list comes from. */
    build_native_image(&n);
    n.code[p + 1] = insn_adrp(9, native_vm(p + 1), NATIVE_SLOT_VM & ~0xfffULL);
    n.code[p + 2] = insn_ldr(true, 9, 9, 0x10);
    native_encode(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    GLUON_ASSERT(loc.app_cache_slot_vm == NATIVE_SLOT_VM);

    /* The list formed once with an immediate offset and copied into x0 for each call; the app id copied as w1. */
    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_SLOT_ADRP + 3] = 0x911a4278u; /* add x24, x19, #0x690 */
    n.code[p + NATIVE_PLATFORM_SLOT_ADRP + 4] = 0xaa1803e0u; /* mov x0, x24 */
    n.code[p + NATIVE_PLATFORM_FIND_BL - 2] = 0xaa1803e0u;   /* mov x0, x24 */
    n.code[p + NATIVE_PLATFORM_FIND_BL - 1] = 0x2a1603e1u;   /* mov w1, w22 */
    native_encode(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    GLUON_ASSERT(loc.app_list_offset == 0x690);
    GLUON_ASSERT(loc.app_cache_wait_vm == native_vm(NATIVE_WAIT_INDEX));
    GLUON_ASSERT(loc.app_list_find_vm == native_vm(NATIVE_FIND_INDEX));
}

static void test_locate_native_build_check_needs_a_build_check_naming_every_build_string(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    build_native_image(&n);
    n.code[NATIVE_BUILD_INDEX + NATIVE_BUILD_MACOS64_ADRP + 1] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check not found"));
    GLUON_ASSERT(loc.platform_check_vm == 0 && loc.build_check_vm == 0);
}

static void test_locate_native_build_check_needs_one_function_naming_every_build_string(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;

    build_native_image(&n);
    native_add_function(&n, n.apple_silicon_str, 0);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    GLUON_ASSERT(loc.build_check_vm == native_vm(NATIVE_BUILD_INDEX));

    build_native_image(&n);
    native_add_function(&n, n.apple_silicon_str, n.macos64_str);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check is ambiguous"));
}

static void test_locate_native_build_check_forgets_registers_a_call_or_a_write_takes(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t p = NATIVE_PLATFORM_INDEX;

    /* The list's offset in x9, which the wait call may overwrite before find. */
    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_WAIT_BL - 2] = 0x5282d209u; /* mov w9, #0x1690 */
    n.code[p + NATIVE_PLATFORM_WAIT_BL - 1] = 0x8b090260u; /* add x0, x19, x9 */
    n.code[p + NATIVE_PLATFORM_FIND_BL - 2] = 0x8b090260u; /* add x0, x19, x9 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup calls not found"));

    /* x0 overwritten between the list's address and the call to find. */
    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_FIND_BL - 1] = insn_ldr(true, 0, 20, 0);
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup calls not found"));

    /* The offset register reloaded from memory before the second call. */
    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_FIND_BL - 2] = insn_ldr(false, 23, 20, 8);
    n.code[p + NATIVE_PLATFORM_FIND_BL - 1] = 0x8b170260u; /* add x0, x19, x23 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup calls not found"));
}

static void test_locate_native_build_check_needs_a_caller_that_gives_the_found_app(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t c = NATIVE_CALLER_INDEX;

    build_native_image(&n);
    n.code[c + NATIVE_CALLER_APP_TO_X0] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check never takes a found app"));
    GLUON_ASSERT(loc.build_check_vm == 0);

    /* The register holding the app is reloaded before it reaches x0. */
    build_native_image(&n);
    n.code[c + NATIVE_CALLER_APP_TO_X0 - 1] = insn_ldr(true, 23, 19, 8);
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check never takes a found app"));
}

static void test_locate_native_build_check_names_a_missing_string(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;

    build_native_image(&n);
    snprintf(n.anchor.platform_strings[1], ANCHOR_STR_MAX, "%s", "not_a_key");
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform string not found"));

    build_native_image(&n);
    snprintf(n.anchor.build_strings[1], ANCHOR_STR_MAX, "%s", "not_an_os");
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build string not found"));

    build_native_image(&n);
    snprintf(n.anchor.tracking_strings[1], ANCHOR_STR_MAX, "%s", "CCompatManager::NotThere");
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "tracking string not found"));

    /* More references to a tracking string than the scan keeps. */
    build_native_image(&n);
    {
        const size_t f = 210;
        uint64_t str = macho_image_find_string(&n.image, n.anchor.tracking_strings[1]);
        n.code[f] = 0xd10103ffu; /* sub sp, sp, #0x40 */
        for (size_t r = 0; r < 5; r++) {
            n.code[f + 1 + 2 * r] = insn_adrp(1, native_vm(f + 1 + 2 * r), str & ~0xfffULL);
            n.code[f + 2 + 2 * r] = insn_add_imm(1, 1, (uint32_t)(str & 0xfff));
        }
        n.code[f + 11] = 0xd65f03c0u;
        native_encode(&n);
    }
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "tracking string has too many references"));

    /* Another function names a tracking string too. */
    build_native_image(&n);
    native_add_function(&n, macho_image_find_string(&n.image, n.anchor.tracking_strings[1]), 0);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "tracking anchor is ambiguous"));

    /* The string is there but no code names it. */
    build_native_image(&n);
    n.code[NATIVE_REBUILD_INDEX + 3] = 0xd503201fu; /* the add that forms the second tracking string */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "tracking anchor not found"));
}

static void test_locate_native_build_check_needs_the_macos_question_only_from_the_tracking(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t c = NATIVE_CALLER_INDEX;

    build_native_image(&n);
    n.code[c + NATIVE_CALLER_PLATFORM_BL - 1] = 0x52800022u; /* mov w2, #1 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check judges the macOS build outside the tracking"));

    build_native_image(&n);
    n.code[c + NATIVE_CALLER_PLATFORM_BL - 1] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check question not read"));

    /* The other question is Steam's business: the hook leaves it alone, asked or not. */
    build_native_image(&n);
    n.code[c + NATIVE_CALLER_PLATFORM_BL] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);

    /* Only the other question: nothing for the hook to judge. */
    build_native_image(&n);
    n.code[NATIVE_TRACKING_CHECK_BL - 1] = 0x52800002u; /* mov w2, #0 */
    n.code[NATIVE_REBUILD_INDEX + 4] = 0x52800002u;     /* mov w2, #0 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check is never asked about the macOS build"));

    /* A question that is neither. */
    build_native_image(&n);
    n.code[NATIVE_REBUILD_INDEX + 4] = 0x52800042u; /* mov w2, #2 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check question not read"));

    /* The tool's question in the caller's own block, but another path jumps in right before the call. */
    build_native_image(&n);
    n.code[NATIVE_SPARE_INDEX] = insn_b(native_vm(NATIVE_SPARE_INDEX), native_vm(c + NATIVE_CALLER_PLATFORM_BL));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check question not read"));
}

static void test_locate_native_build_check_reads_the_os_type_steam_asks_about(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t c = NATIVE_CALLER_INDEX, f = NATIVE_SPARE_INDEX;

    build_native_image(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    GLUON_ASSERT(loc.build_os_type == -82);

    build_native_image(&n);
    n.code[c + NATIVE_CALLER_BUILD_BL - 1] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check OS type not read"));

    /* Another guarded caller that gives it a found app asks about another OS type. */
    build_native_image(&n);
    native_call(&n, f, NATIVE_FIND_INDEX);
    n.code[f + 1] = 0xaa0003f7u; /* mov x23, x0 */
    native_call(&n, f + 2, NATIVE_HELPER_INDEX);
    n.code[f + 3] = 0x528000e1u; /* mov w1, #7 */
    native_call(&n, f + 4, NATIVE_HELPER_INDEX);
    n.code[f + 5] = 0x340000a0u; /* cbz w0, +0x14 (past the call) */
    n.code[f + 6] = 0xaa1703e0u; /* mov x0, x23 */
    n.code[f + 7] = 0x528000e1u; /* mov w1, #7 */
    native_call(&n, f + 8, NATIVE_BUILD_INDEX);
    n.code[f + 9] = 0xd65f03c0u;
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check guard is ambiguous"));
}

static void test_locate_native_build_check_needs_steams_guard_before_the_build_check(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t c = NATIVE_CALLER_INDEX;

    build_native_image(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    GLUON_ASSERT(loc.os_type_vm == native_vm(NATIVE_HELPER_INDEX));
    GLUON_ASSERT(loc.os_compat_vm == native_vm(NATIVE_COMPAT_INDEX));

    /* No test of the comparison's result before the call. */
    build_native_image(&n);
    n.code[c + NATIVE_CALLER_BUILD_BL - 3] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check guard not found"));

    /* The comparison does not get the running OS type in x0. */
    build_native_image(&n);
    n.code[c + NATIVE_CALLER_BUILD_BL - 5] = 0xaa1703e0u; /* mov x0, x23 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check guard not found"));

    /* The build check asks about another OS type than the guard compared. */
    build_native_image(&n);
    n.code[c + NATIVE_CALLER_BUILD_BL - 1] = 0x528000e1u; /* mov w1, #7 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check OS type not read"));

    /* A bool is tested in w0; testing all of x0 is not Steam's guard. */
    build_native_image(&n);
    n.code[c + NATIVE_CALLER_BUILD_BL - 3] = 0xb4000080u; /* cbz x0, past the call */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check guard not found"));

    /* A test of another bit, or one that lands before the call, is no guard. */
    build_native_image(&n);
    n.code[c + NATIVE_CALLER_BUILD_BL - 3] = 0x36080100u; /* tbz w0, #1, +0x20 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check guard not found"));
    build_native_image(&n);
    n.code[c + NATIVE_CALLER_BUILD_BL - 3] = 0xaa1703e0u; /* mov x0, x23 */
    n.code[c + NATIVE_CALLER_BUILD_BL - 2] = 0x34000020u; /* cbz w0, +4 (before the call) */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check guard not found"));

    /* A test of another register. */
    build_native_image(&n);
    n.code[c + NATIVE_CALLER_BUILD_BL - 3] = 0x34000101u; /* cbz w1, +0x20 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check guard not found"));

    /* x0 replaced between the OS type and the comparison. */
    build_native_image(&n);
    native_call(&n, c + NATIVE_CALLER_OS_TYPE_BL - 2, NATIVE_HELPER_INDEX); /* bl os_type */
    n.code[c + NATIVE_CALLER_OS_TYPE_BL - 1] = 0x12800a21u;                 /* mov w1, #-0x52 */
    n.code[c + NATIVE_CALLER_OS_TYPE_BL] = 0xaa1703e0u;                     /* mov x0, x23 */
    n.code[c + NATIVE_CALLER_OS_TYPE_BL + 1] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check guard not found"));

    /* Steam tests the comparison's bool with tbz. */
    build_native_image(&n);
    n.code[c + NATIVE_CALLER_BUILD_BL - 3] = 0x360000c0u; /* tbz w0, #0, +0x18 (past the call) */
    native_encode(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);

    /* A path from between the lookup and the guard jumps over the guard. */
    build_native_image(&n);
    n.code[c + 8] = 0x54000181u; /* b.ne +0x30: to the copy of the app into x0 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check guard not found"));

    /* A path inside the stretch skips the copy of the app into x0. */
    build_native_image(&n);
    n.code[c + 8] = 0x540001a1u; /* b.ne +0x34: past the copy */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check never takes a found app"));

    /* A branch inside the stretch that goes back. */
    build_native_image(&n);
    n.code[c + 8] = 0x54ffffe1u; /* b.ne -4 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check never takes a found app"));

    /* Code elsewhere jumps between the lookup and the call: the found app is not proven there. */
    build_native_image(&n);
    n.code[NATIVE_SPARE_INDEX] = insn_b(native_vm(NATIVE_SPARE_INDEX), native_vm(c + NATIVE_CALLER_BUILD_BL - 1));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check never takes a found app"));
}

static void test_locate_native_build_check_sees_tail_calls_and_taken_addresses(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t f = NATIVE_SPARE_INDEX;

    /* A tail call that asks the macOS question from outside the tracking. */
    build_native_image(&n);
    n.code[f] = 0x52800022u; /* mov w2, #1 */
    n.code[f + 1] = insn_b(native_vm(f + 1), native_vm(NATIVE_PLATFORM_INDEX));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check judges the macOS build outside the tracking"));

    /* A wrapper that passes its own question on. */
    build_native_image(&n);
    n.code[f + 1] = insn_b(native_vm(f + 1), native_vm(NATIVE_PLATFORM_INDEX));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check question not read"));

    /* Code that takes either check's address to call it through a register. */
    build_native_image(&n);
    n.code[f] = insn_adrp(16, native_vm(f), native_vm(NATIVE_PLATFORM_INDEX) & ~0xfffULL);
    n.code[f + 1] = insn_add_imm(16, 16, (uint32_t)(native_vm(NATIVE_PLATFORM_INDEX) & 0xfff));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check is called through a pointer"));

    build_native_image(&n);
    n.code[f] = insn_adrp(16, native_vm(f), native_vm(NATIVE_BUILD_INDEX) & ~0xfffULL);
    n.code[f + 1] = insn_add_imm(16, 16, (uint32_t)(native_vm(NATIVE_BUILD_INDEX) & 0xfff));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check is called through a pointer"));

    /* The linker's near form of that pair. */
    build_native_image(&n);
    n.code[f] = insn_adr(16, native_vm(f), native_vm(NATIVE_PLATFORM_INDEX));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check is called through a pointer"));
}

static void test_locate_native_build_check_reads_the_app_lookup_only_straight(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t p = NATIVE_PLATFORM_INDEX;

    /* A branch inside the lookup skips the cache load and the offset: where the paths meet, no list is known. */
    build_native_image(&n);
    n.code[p + 8] = 0xb40000a2u; /* cbz x2, +20 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup calls not found"));

    /* A profiler scope at the start: a branch over a call that leaves the lookup's registers alone. */
    build_native_image(&n);
    n.code[p + 2] = 0xaa0103f6u; /* mov x22, x1 */
    n.code[p + 4] = 0x34000048u; /* cbz w8, +8 */
    native_call(&n, p + 5, NATIVE_HELPER_INDEX);
    n.code[p + 6] = n.code[p + 7] = n.code[p + 8] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    GLUON_ASSERT(loc.app_cache_slot_vm == NATIVE_SLOT_VM && loc.app_list_offset == 0x1690);

    /* A branch over the wait call: one path does not wait. */
    build_native_image(&n);
    n.code[p + 8] = insn_cbz(2, native_vm(p + 8), native_vm(p + NATIVE_PLATFORM_WAIT_BL + 1)); /* cbz x2 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup skips a call on some path"));

    /* A branch that goes back. */
    build_native_image(&n);
    n.code[p + 8] = insn_b(native_vm(p + 8), native_vm(p + 6));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup branches back"));

    /* Another path jumps into the lookup before find. */
    build_native_image(&n);
    n.code[NATIVE_SPARE_INDEX] = insn_b(native_vm(NATIVE_SPARE_INDEX), native_vm(p + NATIVE_PLATFORM_FIND_BL - 1));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup is jumped into"));

    /* A 32-bit copy keeps the app id, not a pointer: the list copied as w0 is no list. */
    build_native_image(&n);
    n.code[p + NATIVE_PLATFORM_SLOT_ADRP + 3] = 0x911a4278u; /* add x24, x19, #0x690 */
    n.code[p + NATIVE_PLATFORM_SLOT_ADRP + 4] = 0xaa1803e0u; /* mov x0, x24 */
    n.code[p + NATIVE_PLATFORM_FIND_BL - 2] = 0x2a1803e0u;   /* mov w0, w24 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup calls not found"));
}

/* Another caller of the build check at index 210 that keeps the app in x19 on both arms of an if/else. */
static void native_add_if_else_caller(NativeImage *n, uint32_t else_arm) {
    const size_t f = 210;
    native_call(n, f, NATIVE_FIND_INDEX);
    n->code[f + 1] = 0xb4000060u; /* cbz x0, +12: the else arm */
    n->code[f + 2] = 0xaa0003f3u; /* mov x19, x0 */
    n->code[f + 3] = 0x14000002u; /* b +8: the join */
    n->code[f + 4] = else_arm;
    native_call(n, f + 5, NATIVE_HELPER_INDEX); /* the running OS type */
    n->code[f + 6] = 0x12800a21u;               /* mov w1, #-82 */
    native_call(n, f + 7, NATIVE_HELPER_INDEX); /* the comparison */
    n->code[f + 8] = 0x34000080u;               /* cbz w0, +16: past the call */
    n->code[f + 9] = 0xaa1303e0u;               /* mov x0, x19 */
    n->code[f + 10] = 0x12800a21u;              /* mov w1, #-82 */
    native_call(n, f + 11, NATIVE_BUILD_INDEX);
    n->code[f + 12] = 0xd65f03c0u;
    native_encode(n);
}

static void test_locate_native_build_check_joins_the_arms_of_an_if_else(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t app_to_x0 = NATIVE_CALLER_INDEX + NATIVE_CALLER_APP_TO_X0; /* the usual caller no longer counts */

    build_native_image(&n);
    n.code[app_to_x0] = 0xd503201fu;
    native_add_if_else_caller(&n, 0xaa0003f3u /* mov x19, x0 */);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);

    build_native_image(&n);
    n.code[app_to_x0] = 0xd503201fu;
    native_add_if_else_caller(&n, 0xd503201fu /* the else arm keeps nothing */);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check never takes a found app"));
}

/* n pairs of `mov w2, #0` and a call to the platform check (the tool question), from the extra index on. */
static void native_add_tool_questions(NativeImage *n, size_t count) {
    for (size_t i = 0; i < count; i++) {
        n->code[NATIVE_EXTRA_INDEX + 2 * i] = 0x52800002u; /* mov w2, #0 */
        native_call(n, NATIVE_EXTRA_INDEX + 2 * i + 1, NATIVE_PLATFORM_INDEX);
    }
    native_encode(n);
}

/* n calls to the build check that give it no found app, from the extra index on. */
static void native_add_build_calls(NativeImage *n, size_t count) {
    for (size_t i = 0; i < count; i++) native_call(n, NATIVE_EXTRA_INDEX + i, NATIVE_BUILD_INDEX);
    native_encode(n);
}

/* n references to the first build string, from the extra index on. */
static void native_add_build_string_refs(NativeImage *n, size_t count) {
    for (size_t i = 0; i < count; i++) {
        size_t at = NATIVE_EXTRA_INDEX + 2 * i;
        n->code[at] = insn_adrp(1, native_vm(at), n->apple_silicon_str & ~0xfffULL);
        n->code[at + 1] = insn_add_imm(1, 1, (uint32_t)(n->apple_silicon_str & 0xfff));
    }
    native_encode(n);
}

/* The second tracking function naming itself count times. */
static void native_name_rebuild(NativeImage *n, size_t count) {
    const size_t r = NATIVE_REBUILD_INDEX;
    uint64_t str = macho_image_find_string(&n->image, n->anchor.tracking_strings[1]);
    for (size_t i = 1; i < count; i++) {
        n->code[r + 4 + 2 * i] = insn_adrp(1, native_vm(r + 4 + 2 * i), str & ~0xfffULL);
        n->code[r + 5 + 2 * i] = insn_add_imm(1, 1, (uint32_t)(str & 0xfff));
    }
    n->code[r + 4 + 2 * count] = 0xd65f03c0u;
    native_encode(n);
}

static void test_locate_native_build_check_keeps_its_limits(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;

    /* 64 callers of the platform check (the tracking functions and Steam's app state have 3). */
    build_native_image(&n);
    native_add_tool_questions(&n, 61);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    build_native_image(&n);
    native_add_tool_questions(&n, 62);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check has too many callers"));

    /* 64 callers of the build check. */
    build_native_image(&n);
    native_add_build_calls(&n, 63);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    build_native_image(&n);
    native_add_build_calls(&n, 64);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check has too many callers"));

    /* 16 references to the first build string. */
    build_native_image(&n);
    native_add_build_string_refs(&n, 15);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    build_native_image(&n);
    native_add_build_string_refs(&n, 16);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build string has too many references"));

    /* 4 references to a tracking string. */
    build_native_image(&n);
    native_name_rebuild(&n, 4);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    build_native_image(&n);
    native_name_rebuild(&n, 5);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "tracking string has too many references"));
}

static void test_locate_native_build_check_rejects_two_slots(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t p = NATIVE_PLATFORM_INDEX;

    /* The wait gets a list from another slot than find. */
    build_native_image(&n);
    n.code[p + 6] = insn_adrp(24, native_vm(p + 6), NATIVE_SLOT_VM & ~0xfffULL);
    n.code[p + 8] = 0xf9475319u;  /* ldr x25, [x24, #0xea0]: the slot after the cache's */
    n.code[p + 13] = 0x8b170320u; /* add x0, x25, x23 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app cache slot is ambiguous"));
}

/* The tracking functions are the functions the image's function starts put the references in, bounded by the
 * anchor's distances. */
static void test_locate_native_build_check_reads_the_tracking_functions_from_the_function_starts(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;

    /* No table: nothing is known about functions. */
    build_native_image(&n);
    n.image.function_starts = NULL;
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "image lists no function starts"));

    /* No function starts at or before the reference. */
    build_native_image(&n);
    native_set_function_starts(&n, k_native_function_starts + 1,
                               sizeof(k_native_function_starts) / sizeof(k_native_function_starts[0]) - 1);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "tracking string is referenced outside a function"));

    /* The function starts further back than the anchor allows. */
    build_native_image(&n);
    n.anchor.tracking_scan_back = 16;
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "tracking string is referenced too far into its function"));

    /* The tracking ends where the next function starts, whatever the anchor's window: the platform check's own
     * caller in Steam's app state lies past it. */
    build_native_image(&n);
    n.anchor.tracking_scan_window = 4096;
    n.code[NATIVE_CALLER_INDEX + NATIVE_CALLER_PLATFORM_BL - 1] = 0x52800022u; /* mov w2, #1 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check judges the macOS build outside the tracking"));

    /* And at the anchor's window, whatever the function: the first tracking function's question lies past 64 bytes,
     * the second one's within them. */
    build_native_image(&n);
    n.anchor.tracking_scan_window = 64;
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "platform check judges the macOS build outside the tracking"));
}

/* More shapes of the path from find to the build check call. */
static void test_locate_native_build_check_joins_at_the_build_check_call(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t e = NATIVE_EXTRA_INDEX;

    /* A branch straight to the call, on a path where x0 is not the app: the caller takes no found app. */
    build_native_image(&n);
    native_call(&n, e, NATIVE_FIND_INDEX);
    n.code[e + 1] = 0xaa0003f3u;                                                    /* mov x19, x0 */
    n.code[e + 2] = 0xd2800000u;                                                    /* mov x0, #0 */
    n.code[e + 3] = insn_cbz(9, native_vm(e + 3), native_vm(e + 5)) & ~0x80000000u; /* cbz w9, the call */
    n.code[e + 4] = 0xaa1303e0u;                                                    /* mov x0, x19 */
    native_call(&n, e + 5, NATIVE_BUILD_INDEX);
    native_encode(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);

    /* Code after a b is reached by no path from find: x0 is still the app at the call, so this caller needs Steam's
     * guard. */
    build_native_image(&n);
    native_call(&n, e, NATIVE_FIND_INDEX);
    n.code[e + 1] = insn_b(native_vm(e + 1), native_vm(e + 3));
    n.code[e + 2] = 0xd2800000u; /* mov x0, #0 */
    native_call(&n, e + 3, NATIVE_BUILD_INDEX);
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check guard not found"));
}

/* A platform check of its own at the extra index, which the tracking functions call instead: its lookup starts
 * with branches forward, each to a target of its own. */
static void native_platform_check_with_branches(NativeImage *n, size_t branches) {
    const size_t e = NATIVE_EXTRA_INDEX;
    size_t at = e;
    n->code[at++] = 0xd10143ffu; /* sub sp, sp, #0x50 */
    n->code[at++] = 0xa9015ff8u; /* stp x24, x23, [sp, #0x10] */
    n->code[at++] = 0xaa0103f6u; /* mov x22, x1 */
    size_t first_target = at + branches;
    for (size_t k = 0; k < branches; k++, at++) {
        n->code[at] = 0x34000009u | (((uint32_t)(first_target + k - at) & 0x7ffffu) << 5); /* cbz w9, (its target) */
    }
    at += branches; /* the targets: nops */
    n->code[at] = insn_adrp(8, native_vm(at), NATIVE_SLOT_VM & ~0xfffULL);
    n->code[at + 1] = insn_add_imm(8, 8, NATIVE_SLOT_VM & 0xfff);
    n->code[at + 2] = 0xf9400113u; /* ldr x19, [x8] */
    n->code[at + 3] = 0x5282d217u; /* mov w23, #0x1690 */
    n->code[at + 4] = 0x8b170260u; /* add x0, x19, x23 */
    native_call(n, at + 5, NATIVE_WAIT_INDEX);
    n->code[at + 6] = 0x8b170260u; /* add x0, x19, x23 */
    n->code[at + 7] = 0xaa1603e1u; /* mov x1, x22 */
    native_call(n, at + 8, NATIVE_FIND_INDEX);
    n->code[at + 9] = insn_adrp(1, native_vm(at + 9), n->oslist_str & ~0xfffULL);
    n->code[at + 10] = insn_add_imm(1, 1, (uint32_t)(n->oslist_str & 0xfff));
    n->code[at + 11] = insn_adrp(1, native_vm(at + 11), n->osarch_str & ~0xfffULL);
    n->code[at + 12] = insn_add_imm(1, 1, (uint32_t)(n->osarch_str & 0xfff));
    n->code[at + 13] = 0xd65f03c0u;
    native_call(n, NATIVE_TRACKING_CHECK_BL, e);
    native_call(n, NATIVE_REBUILD_INDEX + 5, e);
    native_encode(n);
    size_t starts[sizeof(k_native_function_starts) / sizeof(k_native_function_starts[0]) + 1];
    memcpy(starts, k_native_function_starts, sizeof(k_native_function_starts));
    starts[sizeof(starts) / sizeof(starts[0]) - 1] = e;
    native_set_function_starts(n, starts, sizeof(starts) / sizeof(starts[0]));
}

/* The lookup's paths: an if/else, a profiler scope, the slot both paths load, and what fails the read. */
static void test_locate_native_build_check_follows_every_path_of_the_lookup(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t p = NATIVE_PLATFORM_INDEX;

    /* An if/else that passes the app id on both arms. */
    build_native_image(&n);
    n.code[p + 2] = insn_cbz(2, native_vm(p + 2), native_vm(p + 5));
    n.code[p + 3] = 0xaa0103f6u; /* mov x22, x1 */
    n.code[p + 4] = insn_b(native_vm(p + 4), native_vm(p + 6));
    n.code[p + 5] = 0xaa0103f6u; /* mov x22, x1 */
    n.code[p + 7] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    /* One arm that does not, either one. */
    n.code[p + 5] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup does not pass the app id"));
    n.code[p + 3] = 0xd503201fu;
    n.code[p + 5] = 0xaa0103f6u; /* mov x22, x1 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup does not pass the app id"));

    /* Both paths load the cache: from one slot it is the cache, from two it is no cache. */
    build_native_image(&n);
    n.code[p + 2] = 0xaa0103f6u; /* mov x22, x1 */
    n.code[p + 3] = insn_adrp(24, native_vm(p + 3), NATIVE_SLOT_VM & ~0xfffULL);
    n.code[p + 4] = insn_cbz(2, native_vm(p + 4), native_vm(p + 7));
    n.code[p + 5] = 0xf9474f13u; /* ldr x19, [x24, #0xe98]: the same slot */
    n.code[p + 6] = insn_b(native_vm(p + 6), native_vm(p + NATIVE_PLATFORM_SLOT_ADRP + 3));
    n.code[p + 7] = n.code[p + 8] = 0xd503201fu;
    native_encode(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL && loc.app_cache_slot_vm == NATIVE_SLOT_VM);
    n.code[p + 5] = 0xf9475313u; /* ldr x19, [x24, #0xea0]: the next slot */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup calls not found"));

    /* A branch that skips the slot's address: where the paths meet, x8 holds no address. */
    build_native_image(&n);
    n.code[p + 8] = insn_cbz(2, native_vm(p + 8), native_vm(p + NATIVE_PLATFORM_SLOT_ADRP + 2));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app cache load not found"));

    /* A return before the wait: one path leaves without find. */
    build_native_image(&n);
    n.code[p + 2] = 0xaa0103f6u; /* mov x22, x1 */
    n.code[p + 3] = 0x35000041u; /* cbnz w1, +8 */
    n.code[p + 4] = 0xd65f03c0u; /* ret */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup returns before find"));

    /* A switch table: where it jumps is not in the code. */
    build_native_image(&n);
    n.code[p + 8] = 0xd61f0120u; /* br x9 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup jumps through a register"));

    /* A branch past the window. */
    build_native_image(&n);
    n.code[p + 8] = insn_cbz(2, native_vm(p + 8), native_vm(p + 70));
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup branches past its window"));

    /* Eight branches ahead at once, not nine. */
    build_native_image(&n);
    native_platform_check_with_branches(&n, ARM64_PATHS_MAX);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL && loc.platform_check_vm == native_vm(NATIVE_EXTRA_INDEX));
    build_native_image(&n);
    native_platform_check_with_branches(&n, ARM64_PATHS_MAX + 1);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "app lookup has too many branches"));
}

/* Another caller of the build check at the extra index: find, then branches forward, each to a target of its own,
 * then the call, with no app in x0 (only the branches matter). */
static void native_build_caller_with_branches(NativeImage *n, size_t branches) {
    size_t at = NATIVE_EXTRA_INDEX;
    native_call(n, at++, NATIVE_FIND_INDEX);
    size_t first_target = at + branches;
    for (size_t k = 0; k < branches; k++, at++) {
        n->code[at] = 0x34000009u | (((uint32_t)(first_target + k - at) & 0x7ffffu) << 5); /* cbz w9 */
    }
    at += branches;
    n->code[at++] = 0xd2800000u; /* mov x0, #0 */
    native_call(n, at, NATIVE_BUILD_INDEX);
    native_encode(n);
}

/* The path from find to the build check call: a loop drops only the paths before it, a jump through a register leaves
 * nothing proven, and the branches ahead are capped. */
static void test_locate_native_build_check_follows_the_path_to_the_build_check(void) {
    static NativeImage n;
    NativeBuildCheckLoc loc;
    const size_t c = NATIVE_CALLER_INDEX;

    /* A loop after one find call, then another find call that the app comes from. */
    build_native_image(&n);
    n.code[c + 2] = 0x54ffffe1u; /* b.ne -4 */
    native_call(&n, c + 3, NATIVE_FIND_INDEX);
    n.code[c + 4] = 0xaa0003f7u; /* mov x23, x0 */
    native_encode(&n);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);

    /* A jump through a register between find and the call. */
    build_native_image(&n);
    n.code[c + 8] = 0xd61f0120u; /* br x9 */
    native_encode(&n);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check never takes a found app"));

    /* Eight branches ahead at once, not nine. */
    build_native_image(&n);
    native_build_caller_with_branches(&n, ARM64_PATHS_MAX);
    GLUON_ASSERT(locate_native(&n, &loc) == NULL);
    build_native_image(&n);
    native_build_caller_with_branches(&n, ARM64_PATHS_MAX + 1);
    GLUON_ASSERT(failed_with(locate_native(&n, &loc), "build check caller has too many branches"));
}

static void test_macho_decode_mov_wide(void) {
    uint8_t rd = 0;
    uint64_t value = 0;
    GLUON_ASSERT(macho_decode_mov_wide(0x12800a21u, &rd, &value) && rd == 1 &&
                 (int32_t)value == -82); /* mov w1, #-82 */
    GLUON_ASSERT(value == 0xffffffaeu);
    GLUON_ASSERT(macho_decode_mov_wide(0xd2a00022u, &rd, &value) && rd == 2 &&
                 value == 0x10000u); /* mov x2, #0x10000 */
    GLUON_ASSERT(macho_decode_mov_wide(0x92a00023u, &rd, &value) && rd == 3 &&
                 value == ~0x10000ULL);                                                     /* movn x3, #1, lsl 16 */
    GLUON_ASSERT(macho_decode_mov_wide(0x52800022u, &rd, &value) && rd == 2 && value == 1); /* mov w2, #1 */
    GLUON_ASSERT(!macho_decode_mov_wide(0xaa0003f7u, &rd, &value));                         /* mov x23, x0 */
}

static void test_compat_proto_decodes_requests(void) {
    const uint8_t get_req[] = {0x08, 0x88, 0xf7, 0x19};
    uint32_t appid = 0;
    GLUON_ASSERT(compat_proto_decode_get_tools_req(get_req, sizeof(get_req), &appid));
    GLUON_ASSERT(appid == 424840);

    const uint8_t spec_req[] = {0x08, 0xbe, 0xe9, 0x11, 0x12, 0x0c, 'g', 'l', 'u',
                                'o',  'n',  '_',  'p',  'r',  'o',  't', 'o', 'n'};
    char tool[64];
    GLUON_ASSERT(compat_proto_decode_specify_req(spec_req, sizeof(spec_req), &appid, tool, sizeof(tool)));
    GLUON_ASSERT(appid == 292030 && strcmp(tool, "gluon_proton") == 0);

    char short_tool[6];
    GLUON_ASSERT(compat_proto_decode_specify_req(spec_req, sizeof(spec_req), &appid, short_tool, sizeof(short_tool)));
    GLUON_ASSERT(strcmp(short_tool, "gluon") == 0);

    const uint8_t truncated[] = {0x08, 0xbe, 0xe9, 0x11, 0x12, 0x0c, 'g'};
    GLUON_ASSERT(!compat_proto_decode_specify_req(truncated, sizeof(truncated), &appid, tool, sizeof(tool)));
}

static void test_compat_proto_encodes_tools_response(void) {
    CompatToolEntry tools[1] = {
        {.name = "gluon_proton", .display_name = "Gluon", .is_default = true, .is_active = true}};
    uint8_t resp[256];
    int rlen = compat_proto_encode_get_tools_resp(resp, sizeof(resp), tools, 1, "gluon_proton", "gluon_proton");
    const uint8_t expected[] = {
        0x0a, 0x19,                                                               /* tools[0], 25 bytes */
        0x0a, 0x0c, 'g',  'l',  'u', 'o', 'n', '_', 'p', 'r', 'o', 't', 'o', 'n', /* name */
        0x12, 0x05, 'G',  'l',  'u', 'o', 'n',                                    /* display_name */
        0x18, 0x01, 0x20, 0x01,                                                   /* is_default, is_active */
        0x1a, 0x0c, 'g',  'l',  'u', 'o', 'n', '_', 'p', 'r', 'o', 't', 'o', 'n', /* selected tool */
        0x22, 0x0c, 'g',  'l',  'u', 'o', 'n', '_', 'p', 'r', 'o', 't', 'o', 'n', /* default tool */
    };
    GLUON_ASSERT(rlen == (int)sizeof(expected) && memcmp(resp, expected, sizeof(expected)) == 0);
    GLUON_ASSERT(compat_proto_encode_get_tools_resp(resp, 8, tools, 1, "gluon_proton", "gluon_proton") == -1);

    /* A game left on the default: the UI matches the selected tool with ===, so the empty name must be sent. */
    static const uint8_t k_empty_selected[] = {0x1a, 0x00};
    rlen = compat_proto_encode_get_tools_resp(resp, sizeof(resp), tools, 1, "", "gluon_proton");
    GLUON_ASSERT(rlen > 0);
    GLUON_ASSERT(memmem(resp, (size_t)rlen, k_empty_selected, sizeof(k_empty_selected)) != NULL);
}

static void test_webpatch_targets_every_steamui_script(void) {
    GLUON_ASSERT(webpatch_is_steamui_script("/Users/u/Steam/steamui/sp.js"));
    GLUON_ASSERT(webpatch_is_steamui_script("/Users/u/Steam/steamui/chunk~5ad53110ba.js"));
    GLUON_ASSERT(webpatch_is_steamui_script("/Users/u/Steam/steamui/chunks/library.js"));
    GLUON_ASSERT(!webpatch_is_steamui_script("/Users/u/other/sp.js"));
    GLUON_ASSERT(!webpatch_is_steamui_script("/Users/u/Steam/steamui/sp.js.map"));
    GLUON_ASSERT(!webpatch_is_steamui_script("/Users/u/Steam/steamui/library.css"));
    GLUON_ASSERT(!webpatch_is_steamui_script("/Users/u/Steam/steamui/js"));
    GLUON_ASSERT(!webpatch_is_steamui_script("/Users/u/Steam/steamui/"));
    GLUON_ASSERT(!webpatch_is_steamui_script(NULL));
}

static size_t count_occurrences(const char *haystack, const char *needle) {
    size_t count = 0;
    for (const char *p = strstr(haystack, needle); p; p = strstr(p + 1, needle)) count++;
    return count;
}

static void test_webpatch_replaces_every_gate_in_steam_ui_fixture(void) {
    AnchorDB db;
    load_shipped_anchors(&db);
    size_t len = 0;
    char *fixture =
        enabler_read_file_bounded(GLUON_ENABLER_DIR "/tests/fixtures/sp_compat_snippet.js", 1024 * 1024, &len);
    GLUON_ASSERT(fixture != NULL);
    char *out = NULL;
    size_t out_len = 0;
    uint32_t seen = 0;
    uint32_t patched = 0;
    GLUON_ASSERT(webpatch_apply(fixture, len, &db, &out, &out_len, &seen, &patched));
    GLUON_ASSERT(seen == 7U && patched == 7U && out_len == strlen(out));
    GLUON_ASSERT(count_occurrences(out, "(!0)") == count_occurrences(fixture, "(!0)") + 4);
    GLUON_ASSERT(strstr(out, "(0,h.CI)()") == NULL && strstr(out, "(0,C.CI)()") == NULL);
    GLUON_ASSERT(strstr(out, "(!0)&&Rr.push") != NULL);
    GLUON_ASSERT(strstr(out, "visible:gr&&(!0)") != NULL);
    GLUON_ASSERT(strstr(out, "return(!0)?") != NULL);
    free(out);
    free(fixture);
}

static void test_webpatch_reports_anchors_without_a_gate(void) {
    AnchorDB db;
    load_shipped_anchors(&db);
    /* The second anchor is further from any gate than gate_scan_back, so only the first one is patched. */
    char js[512];
    memset(js, 'x', sizeof(js));
    const char *gated = "a&&(0,m.fn)()&&\"#AppProperties_CompatibilityPage\";";
    const char *ungated = "\"#Settings_Page_Compatibility\";";
    memcpy(js, gated, strlen(gated));
    memcpy(js + 300, ungated, strlen(ungated));
    char *out = NULL;
    size_t out_len = 0;
    uint32_t seen = 0;
    uint32_t patched = 0;
    GLUON_ASSERT(webpatch_apply(js, 300 + strlen(ungated), &db, &out, &out_len, &seen, &patched));
    GLUON_ASSERT(seen == 3U && patched == 1U && out != NULL);
    free(out);

    const char *unrelated = "console.log('hello steam');";
    GLUON_ASSERT(webpatch_apply(unrelated, strlen(unrelated), &db, &out, &out_len, &seen, &patched));
    GLUON_ASSERT(out == NULL && seen == 0U && patched == 0U);
}

static void test_webpatch_matches_the_shortest_gate_at_the_start(void) {
    AnchorDB db;
    load_shipped_anchors(&db);
    const char *js = "(0,a.b)()&&\"#AppProperties_CompatibilityPage\";";
    char *out = NULL;
    size_t out_len = 0;
    uint32_t seen = 0;
    uint32_t patched = 0;
    GLUON_ASSERT(webpatch_apply(js, strlen(js), &db, &out, &out_len, &seen, &patched));
    GLUON_ASSERT(patched == 1U && strncmp(out, "(!0)&&", 6) == 0);
    free(out);
}

static void test_webpatch_many_matches_do_not_crowd_out_other_anchors(void) {
    AnchorDB db;
    load_shipped_anchors(&db);
    char js[8192];
    size_t len = 0;
    for (int i = 0; i < 40; i++) {
        len += (size_t)snprintf(js + len, sizeof(js) - len, "(0,m.fn)()&&\"#AppProperties_CompatibilityPage\";");
    }
    len +=
        (size_t)snprintf(js + len, sizeof(js) - len,
                         "(0,m.fn)()&&\"#Settings_Page_Compatibility\";(0,m.fn)()&&\"#Settings_SteamPlay_SteamPlay\";");
    char *out = NULL;
    size_t out_len = 0;
    uint32_t seen = 0;
    uint32_t patched = 0;
    GLUON_ASSERT(webpatch_apply(js, len, &db, &out, &out_len, &seen, &patched));
    GLUON_ASSERT(patched == 7U && count_occurrences(out, "(!0)") == 42);
    GLUON_ASSERT(strstr(out, "(0,m.fn)()") == NULL);
    free(out);
}

static const char k_imports[] = "import{Tn as gt,a,b as c}from\"./chunk~3126832f23.js?contenthash=ab\";";

/* Runs webpatch_apply on prefix + js and returns the patched text (NULL when nothing was patched). */
static char *apply_webpatch(const char *js, uint32_t *seen, uint32_t *patched) {
    AnchorDB db;
    load_shipped_anchors(&db);
    char *out = NULL;
    size_t out_len = 0;
    GLUON_ASSERT(webpatch_apply(js, strlen(js), &db, &out, &out_len, seen, patched));
    return out;
}

static void test_webpatch_patches_a_call_of_an_imported_function(void) {
    uint32_t seen = 0;
    uint32_t patched = 0;
    char js[512];
    snprintf(js, sizeof(js), "%sgt()&&o.push({title:A(`#AppProperties_CompatibilityPage`)});", k_imports);
    char *out = apply_webpatch(js, &seen, &patched);
    GLUON_ASSERT(out != NULL && seen == 1U && patched == 1U);
    GLUON_ASSERT(strstr(out, "(!0)&&o.push({title:A(`#AppProperties_CompatibilityPage`)});") != NULL);
    GLUON_ASSERT(strstr(out, "gt()") == NULL && strncmp(out, k_imports, strlen(k_imports)) == 0);
    free(out);

    snprintf(js, sizeof(js), "%sfunction w(e){return gt()?(0,Y.jsxs)(J,{label:A(`#Settings_SteamPlay_SteamPlay`)",
             k_imports);
    out = apply_webpatch(js, &seen, &patched);
    GLUON_ASSERT(out != NULL && seen == 4U && patched == 4U && strstr(out, "return (!0)?") != NULL);
    free(out);
}

static void test_webpatch_import_clause_forms(void) {
    const struct {
        const char *imports;
        bool patched;
    } cases[] = {
        {"import{gt}from\"./c.js\";", true},                              /* unaliased, only entry */
        {"import{a,gt}from\"./c.js\";", true},                            /* unaliased, last entry */
        {"import{gt,a}from\"./c.js\";", true},                            /* unaliased, first entry */
        {"import d,{a as gt}from\"./c.js\";", true},                      /* with a default binding */
        {"import { a as gt , b } from \"./c.js\";", true},                /* spaced */
        {"import{a}from\"./x.js\";import{b as gt}from\"./y.js\";", true}, /* second clause */
        {"import{gt as z}from\"./c.js\";", false},                        /* gt is the exported name, not the binding */
        {"import{gtx,gu}from\"./c.js\";", false},                         /* longer and same-length other names */
        {"import{a asgt}from\"./c.js\";", false},                         /* no space after as */
        {"import{a as}from\"./c.js\";", false},                           /* nothing after as */
        {"import{a gt}from\"./c.js\";", false},                           /* two names without as */
        {"import{a as gt x}from\"./c.js\";", false},                      /* trailing text after the local name */
        {"import{a as gt};", false},                                      /* not followed by from */
        {"import{a as gt}fro", false},                                    /* from cut off by the end of the script */
        {"import{a as gt", false},                                        /* unterminated */
        {"import d{a as gt}from\"./c.js\";", false},                      /* a default binding needs a comma */
        {"import d from\"./c.js\";", false},                              /* no braces */
        {"import d;{a as gt}from\"./c.js\";", false},        /* a default binding followed by something else */
        {"import(\"./c.js\").then(({a as gt})=>0);", false}, /* dynamic import */
        {"reimport{a as gt}from\"./c.js\";", false},         /* the keyword inside a longer name */
        {"x.import{a as gt}from\"./c.js\";", false},         /* a property named import */
        {"/*a as gt,*/var o={a as gt,};", false},            /* `as gt,` outside any import clause */
        {"", false},                                         /* nothing imported */
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        char js[512];
        snprintf(js, sizeof(js), "%sgt()&&A(`#Settings_Page_Compatibility`)", cases[i].imports);
        uint32_t seen = 0;
        uint32_t patched = 0;
        char *out = apply_webpatch(js, &seen, &patched);
        GLUON_ASSERT(seen == 2U);
        GLUON_ASSERT(patched == (cases[i].patched ? 2U : 0U));
        GLUON_ASSERT((out != NULL) == cases[i].patched);
        free(out);
    }
}

static void test_webpatch_leaves_other_calls_alone(void) {
    const char *scripts[] = {
        "import{gt}from\"./c.js\";x.gt()&&A(`#Settings_Page_Compatibility`)",   /* a method call */
        "import{gt}from\"./c.js\";(0,gt)()&&A(`#Settings_Page_Compatibility`)", /* neither accepted form */
        "import{gt}from\"./c.js\";(a)()&&A(`#Settings_Page_Compatibility`)",    /* a call of an expression */
        "import{gt}from\"./c.js\";gt(1)&&A(`#Settings_Page_Compatibility`)",    /* a call with arguments */
        "import{gt}from\"./c.js\";gt&&A(`#Settings_Page_Compatibility`)",       /* not a call */
        "import{1a}from\"./c.js\";1a()&&A(`#Settings_Page_Compatibility`)",     /* not an identifier */
        "gt()&&A(`#Settings_Page_Compatibility`)",                              /* nothing imported, gate first */
    };
    for (size_t i = 0; i < sizeof(scripts) / sizeof(scripts[0]); i++) {
        uint32_t seen = 0;
        uint32_t patched = 0;
        char *out = apply_webpatch(scripts[i], &seen, &patched);
        GLUON_ASSERT(out == NULL && seen == 2U && patched == 0U);
    }
}

static void test_webpatch_nearest_imported_gate_wins_over_other_calls(void) {
    uint32_t seen = 0;
    uint32_t patched = 0;
    char js[512];
    /* A call of a name that is not imported between the gate and the anchor is not the gate. */
    snprintf(js, sizeof(js), "%sgt()&&f()&&A(`#Settings_Page_Compatibility`)", k_imports);
    char *out = apply_webpatch(js, &seen, &patched);
    GLUON_ASSERT(out != NULL && patched == 2U && strstr(out, "(!0)&&f()&&A(") != NULL);
    free(out);
}

static void test_webpatch_patches_both_gate_forms_in_one_script(void) {
    uint32_t seen = 0;
    uint32_t patched = 0;
    char js[1024];
    snprintf(js, sizeof(js),
             "%s(0,h.CI)()&&Rr.push({title:A(`#AppProperties_CompatibilityPage`)}),Compat:{visible:t&&gt(),title:A(`#"
             "Settings_Page_Compatibility`)},function w(){return gt()?A(`#Settings_SteamPlay_SteamPlay`):0}",
             k_imports);
    char *out = apply_webpatch(js, &seen, &patched);
    GLUON_ASSERT(out != NULL && seen == 7U && patched == 7U);
    GLUON_ASSERT(strstr(out, "(0,h.CI)()") == NULL && strstr(out, "gt()") == NULL);
    GLUON_ASSERT(count_occurrences(out, "(!0)") == 3);
    free(out);
}

static void test_webpatch_seen_counts_anchors_without_a_gate(void) {
    uint32_t seen = 0;
    uint32_t patched = 0;
    /* Two occurrences of one anchor, one gated and one not (another component), and an anchor with none. */
    char js[1024];
    snprintf(js, sizeof(js),
             "%sfunction w(){return "
             "gt()?A(`#Settings_SteamPlay_SteamPlay`):0}%*sA(`#Settings_SteamPlay_SteamPlay`)A(`#AppProperties_"
             "CompatibilityPage`)",
             k_imports, 300, "");
    char *out = apply_webpatch(js, &seen, &patched);
    GLUON_ASSERT(out != NULL && seen == 5U && patched == 4U);
    free(out);
}

static void test_webpatch_ok_once_every_anchor_is_patched(void) {
    AnchorDB db;
    load_shipped_anchors(&db);
    WebpatchTracker t;
    webpatch_tracker_init(&t, &db);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 0U, 0U) == WEBPATCH_PENDING); /* a script without anchors */
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 1U, 1U) == WEBPATCH_PENDING);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 6U, 6U) == WEBPATCH_OK);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 1U, 0U) == WEBPATCH_PENDING); /* already decided */
    GLUON_ASSERT(t.outcome == WEBPATCH_OK);
}

static void test_webpatch_ok_wins_when_a_script_completes_the_set_with_an_ungated_anchor(void) {
    AnchorDB db;
    load_shipped_anchors(&db);
    WebpatchTracker t;
    webpatch_tracker_init(&t, &db);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 3U, 3U) == WEBPATCH_PENDING);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 7U, 4U) == WEBPATCH_OK);
}

static void test_webpatch_failed_as_soon_as_a_script_holds_an_anchor_without_a_gate(void) {
    AnchorDB db;
    load_shipped_anchors(&db);
    WebpatchTracker t;
    webpatch_tracker_init(&t, &db);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 1U, 1U) == WEBPATCH_PENDING);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 6U, 2U) == WEBPATCH_FAILED);
    GLUON_ASSERT(t.ungated_anchors == 4U);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 4U, 0U) == WEBPATCH_PENDING); /* already failed */
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 7U, 7U) == WEBPATCH_OK);      /* a later script patches it */
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 4U, 0U) == WEBPATCH_PENDING); /* ok is final */
    GLUON_ASSERT(t.outcome == WEBPATCH_OK);
}

static void test_webpatch_anchor_patched_earlier_does_not_fail_in_a_later_script(void) {
    AnchorDB db;
    load_shipped_anchors(&db);
    WebpatchTracker t;
    webpatch_tracker_init(&t, &db);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 1U, 1U) == WEBPATCH_PENDING);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, 1U, 0U) == WEBPATCH_PENDING); /* names anchor 0, patched before */
    GLUON_ASSERT(t.outcome == WEBPATCH_PENDING);
}

static void test_webpatch_not_failed_when_an_anchor_has_a_gated_and_an_ungated_occurrence(void) {
    AnchorDB db;
    load_shipped_anchors(&db);
    WebpatchTracker t;
    webpatch_tracker_init(&t, &db);
    uint32_t seen = 0;
    uint32_t patched = 0;
    char js[1024];
    snprintf(js, sizeof(js),
             "%sfunction w(){return gt()?A(`#Settings_SteamPlay_SteamPlay`):0}%*sA(`#Settings_SteamPlay_SteamPlay`)",
             k_imports, 300, "");
    char *out = apply_webpatch(js, &seen, &patched);
    GLUON_ASSERT(out != NULL && seen == 4U && patched == 4U);
    free(out);
    GLUON_ASSERT(webpatch_tracker_on_script(&t, seen, patched) == WEBPATCH_PENDING);
}

static const CompatToolsLayout k_test_tools_layout = {.vec_offset = 800,
                                                      .elems_offset = 0,
                                                      .count_offset = 16,
                                                      .entry_stride = 320,
                                                      .name_offset = 72,
                                                      .display_name_offset = 88};
static const CompatMappingsLayout k_test_mappings_layout = {.map_offset = 1016,
                                                            .nodes_offset = 48,
                                                            .count_offset = 72,
                                                            .node_stride = 24,
                                                            .key_offset = 0,
                                                            .val_offset = 8,
                                                            .name_offset = 0};

/* Synthetic Steam objects laid out as the locator reads Steam's code. */
static void test_compat_layout_reads_tools_and_mappings(void) {
    static uint64_t manager[1024], tools[256], nodes[64], mapping_default[8], mapping_game[8];
    const CompatToolsLayout tl = k_test_tools_layout;
    const CompatMappingsLayout l = k_test_mappings_layout;

    uint8_t *tool0 = (uint8_t *)tools;
    uint8_t *tool1 = tool0 + tl.entry_stride;
    *(const char **)(tool0 + tl.name_offset) = "gluon_proton";
    *(const char **)(tool0 + tl.display_name_offset) = "Gluon";
    *(const char **)(tool1 + tl.name_offset) = "proton_9";
    uint8_t *vec = (uint8_t *)manager + tl.vec_offset;
    *(void **)(vec + tl.elems_offset) = tools;
    *(int32_t *)(vec + tl.count_offset) = 2;

    *(const char **)((uint8_t *)mapping_default + l.name_offset) = "gluon_proton";
    *(const char **)((uint8_t *)mapping_game + l.name_offset) = "proton_9";
    uint8_t *node0 = (uint8_t *)nodes;
    uint8_t *node1 = node0 + l.node_stride;
    *(uint32_t *)(node0 + l.key_offset) = 0;
    *(void **)(node0 + l.val_offset) = mapping_default;
    *(uint32_t *)(node1 + l.key_offset) = 292030;
    *(void **)(node1 + l.val_offset) = mapping_game;
    uint8_t *map = (uint8_t *)manager + l.map_offset;
    *(void **)(map + l.nodes_offset) = nodes;
    *(int32_t *)(map + l.count_offset) = 2;

    char name[64];
    compat_webui_layout_mapped_tool(manager, &l, 0, name, sizeof(name));
    GLUON_ASSERT(strcmp(name, "gluon_proton") == 0);
    compat_webui_layout_mapped_tool(manager, &l, 292030, name, sizeof(name));
    GLUON_ASSERT(strcmp(name, "proton_9") == 0);
    compat_webui_layout_mapped_tool(manager, &l, 1, name, sizeof(name));
    GLUON_ASSERT(name[0] == '\0');

    CompatToolEntry entries[4];
    GLUON_ASSERT(compat_webui_layout_tools(manager, &tl, "gluon_proton", "proton_9", entries, 4) == 2);
    GLUON_ASSERT(entries[0].is_default && !entries[0].is_active && strcmp(entries[0].display_name, "Gluon") == 0);
    GLUON_ASSERT(!entries[1].is_default && entries[1].is_active && strcmp(entries[1].display_name, "proton_9") == 0);
}

static void test_compat_layout_survives_bad_pointers(void) {
    static uint64_t manager[1024]; /* every pointer inside is NULL */
    const CompatToolsLayout tl = k_test_tools_layout;
    const CompatMappingsLayout l = k_test_mappings_layout;
    char name[64];
    compat_webui_layout_mapped_tool(NULL, &l, 0, name, sizeof(name));
    GLUON_ASSERT(name[0] == '\0');
    compat_webui_layout_mapped_tool(manager, &l, 0, name, sizeof(name));
    GLUON_ASSERT(name[0] == '\0');
    CompatToolEntry entries[4];
    GLUON_ASSERT(compat_webui_layout_tools(manager, &tl, "", "", entries, 4) == 0);
}

static void test_compat_layout_reads_short_and_long_tagged_strings(void) {
    enum { SSO_FLAG = 23 };
    static char inline_string[24] = "CompatManager.Short";
    GLUON_ASSERT(strcmp(compat_webui_layout_tagged_string((uint64_t)(uintptr_t)inline_string | 1U, SSO_FLAG),
                        "CompatManager.Short") == 0);
    static const char *heap_text = "CompatManager.GetCompatTools#1";
    static uint64_t long_string[3];
    long_string[0] = (uint64_t)(uintptr_t)heap_text;
    ((uint8_t *)long_string)[SSO_FLAG] = 0x80;
    GLUON_ASSERT(strcmp(compat_webui_layout_tagged_string((uint64_t)(uintptr_t)long_string, SSO_FLAG), heap_text) == 0);
    GLUON_ASSERT(compat_webui_layout_tagged_string(0, SSO_FLAG)[0] == '\0');
}

static void test_env_filter(void) {
    char *env1[] = {"PATH=/usr/bin", "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib", NULL};
    GLUON_ASSERT(env_filter_build("/Applications/Steam.app/Contents/MacOS/steam_osx", env1, "libgluon_enabler.dylib") ==
                 NULL);
    GLUON_ASSERT(env_filter_build("/tmp/Steam Helper", env1, "libgluon_enabler.dylib") == NULL);

    char *env_compat[] = {"PATH=/usr/bin",
                          "STEAM_COMPAT_DATA_PATH=/tmp/pfx",
                          "DYLD_INSERT_LIBRARIES=/tmp/gameoverlayrenderer.dylib:/tmp/libgluon_enabler.dylib",
                          "STEAM_DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib:/tmp/libgluon_overlay_glfix.dylib",
                          "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib",
                          NULL};
    char **res_compat = env_filter_build("/tmp/gluon", env_compat, "libgluon_enabler.dylib");
    GLUON_ASSERT(res_compat != NULL);
    GLUON_ASSERT(strcmp(res_compat[2], "DYLD_INSERT_LIBRARIES=/tmp/gameoverlayrenderer.dylib") == 0);
    GLUON_ASSERT(strcmp(res_compat[3], "STEAM_DYLD_INSERT_LIBRARIES=/tmp/libgluon_overlay_glfix.dylib") == 0);
    GLUON_ASSERT(res_compat[4] == NULL);
    env_filter_free(res_compat);

    char *env_single[] = {"PATH=/usr/bin", "DYLD_INSERT_LIBRARIES=/tmp/libgluon_enabler.dylib", NULL};
    char **res_single = env_filter_build("/usr/bin/true", env_single, "libgluon_enabler.dylib");
    GLUON_ASSERT(res_single != NULL && res_single[1] == NULL);
    env_filter_free(res_single);

    char *env_other[] = {"PATH=/usr/bin", "DYLD_INSERT_LIBRARIES=/tmp/a.dylib:/tmp/libgluon_enabler.dylib:/tmp/b.dylib",
                         NULL};
    char **res_other = env_filter_build("/usr/bin/true", env_other, "libgluon_enabler.dylib");
    GLUON_ASSERT(res_other != NULL);
    GLUON_ASSERT(strcmp(res_other[1], "DYLD_INSERT_LIBRARIES=/tmp/a.dylib:/tmp/b.dylib") == 0);
    env_filter_free(res_other);
}

static void test_status_line_format(void) {
    EnablerSteamBuild tested = {
        .reference_build = "1000", .tested = true, .steamclient_uuid = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"};
    char line[512];
    int n = enabler_format_feature_line(line, sizeof(line), "compat_enable", "ok", &tested, "hooked",
                                        "2026-12-06T00:00:00Z");
    GLUON_ASSERT(n > 0);
    GLUON_ASSERT(strcmp(line, "{\"source\":\"enabler\",\"event\":\"feature\",\"feature\":\"compat_enable\","
                              "\"state\":\"ok\",\"reference_build\":\"1000\",\"tested\":true,"
                              "\"detail\":\"hooked\",\"time\":\"2026-12-06T00:00:00Z\"}\n") == 0);

    EnablerSteamBuild untested = tested;
    untested.tested = false;
    n = enabler_format_start_line(line, sizeof(line), "steam_osx", &untested, "2026-12-06T00:00:00Z");
    GLUON_ASSERT(n > 0);
    GLUON_ASSERT(strcmp(line, "{\"source\":\"enabler\",\"event\":\"start\",\"process\":\"steam_osx\","
                              "\"reference_build\":\"1000\",\"tested\":false,"
                              "\"steamclient_uuid\":\"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE\","
                              "\"time\":\"2026-12-06T00:00:00Z\"}\n") == 0);

    /* A binary whose UUID could not be read is neither: it is not reported as untested. */
    EnablerSteamBuild unidentified = untested;
    unidentified.steamclient_uuid[0] = '\0';
    n = enabler_format_feature_line(line, sizeof(line), "compat_enable", "ok", &unidentified, "hooked",
                                    "2026-12-06T00:00:00Z");
    GLUON_ASSERT(n > 0 && strstr(line, "\"reference_build\":\"1000\",\"tested\":null,") != NULL);
    n = enabler_format_start_line(line, sizeof(line), "steam_osx", &unidentified, "2026-12-06T00:00:00Z");
    GLUON_ASSERT(n > 0 && strstr(line, "\"tested\":null,\"steamclient_uuid\":\"\",") != NULL);
}

/* ---- steamclient identity and anchor file lookup ----------------------------------------------------------------- */

enum { FAKE_IMAGE_BYTES = 256, FILE_HEAD_FIXTURE_BYTES = 4096 };

/* A 64-bit Mach-O header with the given load commands (cmd, cmdsize) packed after it; a UUID command carries uuid. */
static size_t fake_macho(uint8_t *buf, cpu_type_t cputype, const uint8_t *uuid, uint32_t extra_cmdsize) {
    memset(buf, 0, FAKE_IMAGE_BYTES);
    struct mach_header_64 hdr = {.magic = MH_MAGIC_64, .cputype = cputype};
    uint8_t *cmd = buf + sizeof(hdr);
    if (extra_cmdsize) {
        struct load_command other = {.cmd = LC_SEGMENT_64, .cmdsize = extra_cmdsize};
        memcpy(cmd, &other, sizeof(other));
        cmd += extra_cmdsize;
        hdr.ncmds++;
    }
    if (uuid) {
        struct uuid_command lc = {.cmd = LC_UUID, .cmdsize = sizeof(lc)};
        memcpy(lc.uuid, uuid, sizeof(lc.uuid));
        memcpy(cmd, &lc, sizeof(lc));
        cmd += sizeof(lc);
        hdr.ncmds++;
    }
    hdr.sizeofcmds = (uint32_t)(cmd - (buf + sizeof(hdr)));
    memcpy(buf, &hdr, sizeof(hdr));
    return sizeof(hdr) + hdr.sizeofcmds;
}

static const uint8_t k_uuid_a[16] = {0x43, 0x13, 0xD7, 0x4A, 0x96, 0x84, 0x36, 0x12,
                                     0x97, 0xC2, 0x2C, 0x05, 0xA0, 0x1D, 0x8E, 0xDF};

static void test_macho_uuid_from_header(void) {
    uint8_t buf[FAKE_IMAGE_BYTES];
    MachoUuid uuid;
    size_t len = fake_macho(buf, CPU_TYPE_ARM64, k_uuid_a, 24);
    GLUON_ASSERT(macho_uuid_from_header((const struct mach_header_64 *)(const void *)buf, len, &uuid));
    GLUON_ASSERT(memcmp(uuid.bytes, k_uuid_a, sizeof(k_uuid_a)) == 0);
    /* An image dyld mapped has no file size to bound the reads. */
    GLUON_ASSERT(macho_uuid_from_header((const struct mach_header_64 *)(const void *)buf, 0, &uuid));

    len = fake_macho(buf, CPU_TYPE_ARM64, NULL, 24);
    GLUON_ASSERT(!macho_uuid_from_header((const struct mach_header_64 *)(const void *)buf, len, &uuid));

    /* The header is cut short of its load commands. */
    len = fake_macho(buf, CPU_TYPE_ARM64, k_uuid_a, 24);
    GLUON_ASSERT(!macho_uuid_from_header((const struct mach_header_64 *)(const void *)buf, len - 1, &uuid));

    /* A load command whose size runs past the commands. */
    len = fake_macho(buf, CPU_TYPE_ARM64, k_uuid_a, 24);
    struct load_command *first = (struct load_command *)(void *)(buf + sizeof(struct mach_header_64));
    first->cmdsize = 4096;
    GLUON_ASSERT(!macho_uuid_from_header((const struct mach_header_64 *)(const void *)buf, len, &uuid));
    GLUON_ASSERT(!macho_uuid_from_header(NULL, len, &uuid));
}

/* A universal header with one slice per cputype, each at offset 0x100 + 0x100 * index. */
static size_t fake_fat(uint8_t *buf, const cpu_type_t *cputypes, uint32_t count) {
    memset(buf, 0, FILE_HEAD_FIXTURE_BYTES);
    struct fat_header fat = {.magic = OSSwapHostToBigInt32(FAT_MAGIC), .nfat_arch = OSSwapHostToBigInt32(count)};
    memcpy(buf, &fat, sizeof(fat));
    for (uint32_t i = 0; i < count; i++) {
        struct fat_arch arch = {.cputype = (cpu_type_t)OSSwapHostToBigInt32((uint32_t)cputypes[i]),
                                .offset = OSSwapHostToBigInt32(0x100 + 0x100 * i),
                                .size = OSSwapHostToBigInt32(0x80)};
        memcpy(buf + sizeof(fat) + i * sizeof(arch), &arch, sizeof(arch));
    }
    return FILE_HEAD_FIXTURE_BYTES;
}

static void test_macho_arm64_slice_range(void) {
    uint8_t buf[FILE_HEAD_FIXTURE_BYTES];
    uint64_t offset = 1, size = 1;
    size_t len = fake_macho(buf, CPU_TYPE_ARM64, k_uuid_a, 0);
    GLUON_ASSERT(macho_arm64_slice_range(buf, len, &offset, &size));
    GLUON_ASSERT(offset == 0 && size == 0);

    len = fake_macho(buf, CPU_TYPE_X86_64, k_uuid_a, 0);
    GLUON_ASSERT(!macho_arm64_slice_range(buf, len, &offset, &size));
    GLUON_ASSERT(!macho_arm64_slice_range(buf, 2, &offset, &size));

    const cpu_type_t both[] = {CPU_TYPE_X86_64, CPU_TYPE_ARM64};
    len = fake_fat(buf, both, 2);
    GLUON_ASSERT(macho_arm64_slice_range(buf, len, &offset, &size));
    GLUON_ASSERT(offset == 0x200 && size == 0x80);
    /* The slice table must fit in the bytes given. */
    GLUON_ASSERT(!macho_arm64_slice_range(buf, sizeof(struct fat_header) + sizeof(struct fat_arch), &offset, &size));

    const cpu_type_t x86_only[] = {CPU_TYPE_X86_64};
    len = fake_fat(buf, x86_only, 1);
    GLUON_ASSERT(!macho_arm64_slice_range(buf, len, &offset, &size));
}

static void test_macho_uuid_text(void) {
    MachoUuid uuid;
    char text[MACHO_UUID_TEXT_BYTES];
    GLUON_ASSERT(macho_uuid_parse("4313D74A-9684-3612-97C2-2C05A01D8EDF", &uuid));
    GLUON_ASSERT(memcmp(uuid.bytes, k_uuid_a, sizeof(k_uuid_a)) == 0);
    macho_uuid_format(&uuid, text);
    GLUON_ASSERT(strcmp(text, "4313D74A-9684-3612-97C2-2C05A01D8EDF") == 0);

    MachoUuid same = uuid;
    GLUON_ASSERT(macho_uuid_equal(&uuid, &same));
    same.bytes[15] ^= 1;
    GLUON_ASSERT(!macho_uuid_equal(&uuid, &same));

    GLUON_ASSERT(!macho_uuid_parse("4313D74A-9684-3612-97C2-2C05A01D8ED", &uuid));
    GLUON_ASSERT(!macho_uuid_parse("4313D74A-9684-3612-97C2-2C05A01D8EDFF", &uuid));
    GLUON_ASSERT(!macho_uuid_parse("4313D74A-9684-3612-97C2-2C05A01D8EDG", &uuid));
    GLUON_ASSERT(!macho_uuid_parse("4313D74A-9684-3612-97C2-2c05a01d8edf", &uuid));
    GLUON_ASSERT(!macho_uuid_parse("4313D74A+9684-3612-97C2-2C05A01D8EDF", &uuid));
    GLUON_ASSERT(!macho_uuid_parse(NULL, &uuid));
}

static void write_bytes(const char *path, const void *data, size_t len) {
    FILE *f = fopen(path, "w");
    GLUON_ASSERT(f != NULL);
    GLUON_ASSERT(fwrite(data, 1, len, f) == len);
    fclose(f);
}

/* ---- crash guard --------------------------------------------------------------------------------------------------
 */

static void remove_dir_files(const char *dir);

enum {
    DUMP_BYTES = 256,
    DUMP_TIMESTAMP_AT = 20,
    DUMP_DIRECTORY_AT = 32,
    DUMP_MISC_AT = 96,
    DUMP_EXCEPTION_AT = 160,
    DUMP_MISC_BYTES = 24,
    DUMP_EXCEPTION_BYTES = 32,
    DUMP_STREAM_MISC = 15,
    DUMP_STREAM_EXCEPTION = 6,
    DUMP_STREAM_OTHER = 3,
};

static const CrashGuardProcess k_crashed_process = {.pid = 99999999, .start = 1000000};

/* A minidump of process written after seconds: a header, a directory of a misc info stream (the process id and start
 * time) and, for a crash, an exception stream. */
static void make_dump(uint8_t *dump, CrashGuardProcess process, uint32_t after, bool crash) {
    memset(dump, 0, DUMP_BYTES);
    memcpy(dump, "MDMP", 4);
    put_u32_le(dump + 8, 2);
    put_u32_le(dump + 12, DUMP_DIRECTORY_AT);
    put_u32_le(dump + DUMP_TIMESTAMP_AT, process.start + after);
    uint8_t *entry = dump + DUMP_DIRECTORY_AT;
    put_u32_le(entry, DUMP_STREAM_MISC);
    put_u32_le(entry + 4, DUMP_MISC_BYTES);
    put_u32_le(entry + 8, DUMP_MISC_AT);
    put_u32_le(entry + 12, crash ? DUMP_STREAM_EXCEPTION : DUMP_STREAM_OTHER);
    put_u32_le(entry + 16, DUMP_EXCEPTION_BYTES);
    put_u32_le(entry + 20, DUMP_EXCEPTION_AT);
    put_u32_le(dump + DUMP_MISC_AT, DUMP_MISC_BYTES);
    put_u32_le(dump + DUMP_MISC_AT + 4, 3); /* the pid and the times are present */
    put_u32_le(dump + DUMP_MISC_AT + 8, process.pid);
    put_u32_le(dump + DUMP_MISC_AT + 12, process.start);
}

/* A folder under the test folder; its files' modification times are now, after k_crashed_process started. */
static void make_dumps_dir(char *dir) {
    GLUON_ASSERT(mkdtemp(dir) != NULL);
}

static void write_dump(const char *dir, const char *name, const uint8_t *dump, size_t len) {
    char path[512];
    snprintf(path, sizeof(path), "%s/%s", dir, name);
    write_bytes(path, dump, len);
}

static bool crash_in_dump(const uint8_t *dump, size_t len) {
    char dir[] = GLUON_TEST_TMP "/dumps-test.XXXXXX";
    make_dumps_dir(dir);
    write_dump(dir, "crash_1.dmp", dump, len);
    bool crashed = crash_guard_has_crash(dir, k_crashed_process);
    remove_dir_files(dir);
    return crashed;
}

static void test_crash_guard_counts_only_a_crash_dump_of_that_process(void) {
    uint8_t dump[DUMP_BYTES];
    make_dump(dump, k_crashed_process, 16, true);
    GLUON_ASSERT(crash_in_dump(dump, sizeof(dump)));

    /* A failed assertion writes a dump without an exception stream. */
    make_dump(dump, k_crashed_process, 16, false);
    GLUON_ASSERT(!crash_in_dump(dump, sizeof(dump)));

    CrashGuardProcess other = k_crashed_process;
    other.pid++;
    make_dump(dump, other, 16, true);
    GLUON_ASSERT(!crash_in_dump(dump, sizeof(dump)));
    other = k_crashed_process;
    other.start++; /* the pid, used again */
    make_dump(dump, other, 16, true);
    GLUON_ASSERT(!crash_in_dump(dump, sizeof(dump)));

    /* Written before the process started, or long after. */
    make_dump(dump, k_crashed_process, 0, true);
    put_u32_le(dump + DUMP_TIMESTAMP_AT, k_crashed_process.start - 1);
    GLUON_ASSERT(!crash_in_dump(dump, sizeof(dump)));
    make_dump(dump, k_crashed_process, CRASH_GUARD_WINDOW_SECONDS, true);
    GLUON_ASSERT(crash_in_dump(dump, sizeof(dump)));
    make_dump(dump, k_crashed_process, CRASH_GUARD_WINDOW_SECONDS + 1, true);
    GLUON_ASSERT(!crash_in_dump(dump, sizeof(dump)));

    /* Misc info that does not state the start time. */
    make_dump(dump, k_crashed_process, 16, true);
    put_u32_le(dump + DUMP_MISC_AT + 4, 1);
    GLUON_ASSERT(!crash_in_dump(dump, sizeof(dump)));
}

static void test_crash_guard_rejects_truncated_and_hostile_dumps(void) {
    uint8_t dump[DUMP_BYTES];
    make_dump(dump, k_crashed_process, 16, true);
    for (size_t len = 0; len < DUMP_EXCEPTION_AT + DUMP_EXCEPTION_BYTES; len += 4) {
        GLUON_ASSERT(!crash_in_dump(dump, len));
    }

    static const struct {
        size_t at;
        uint32_t value;
    } k_hostile[] = {
        {0, 0},                                   /* signature */
        {8, 0xffffffffU},                         /* stream count */
        {12, 0xfffffff0U},                        /* directory */
        {DUMP_DIRECTORY_AT + 4, 0xffffffffU},     /* misc info size */
        {DUMP_DIRECTORY_AT + 8, 0xfffffff0U},     /* misc info */
        {DUMP_DIRECTORY_AT + 16, 0xffffffffU},    /* exception stream size */
        {DUMP_DIRECTORY_AT + 16, 0},              /* an empty exception stream */
        {DUMP_DIRECTORY_AT + 20, DUMP_BYTES - 4}, /* exception stream past the end */
    };
    for (size_t i = 0; i < sizeof(k_hostile) / sizeof(k_hostile[0]); i++) {
        make_dump(dump, k_crashed_process, 16, true);
        put_u32_le(dump + k_hostile[i].at, k_hostile[i].value);
        GLUON_ASSERT(!crash_in_dump(dump, sizeof(dump)));
    }
}

static void test_crash_guard_reads_only_regular_files_and_follows_no_links(void) {
    uint8_t dump[DUMP_BYTES];
    make_dump(dump, k_crashed_process, 16, true);
    char real[] = GLUON_TEST_TMP "/dumps-real.XXXXXX";
    make_dumps_dir(real);
    write_dump(real, "crash_1.dmp", dump, sizeof(dump));
    GLUON_ASSERT(crash_guard_has_crash(real, k_crashed_process));

    char dir[] = GLUON_TEST_TMP "/dumps-test.XXXXXX";
    make_dumps_dir(dir);
    char target[512], path[512];
    snprintf(target, sizeof(target), "%s/crash_1.dmp", real);
    snprintf(path, sizeof(path), "%s/link.dmp", dir);
    GLUON_ASSERT(symlink(target, path) == 0);
    snprintf(path, sizeof(path), "%s/pipe.dmp", dir);
    GLUON_ASSERT(mkfifo(path, 0600) == 0);
    write_dump(dir, "crash.txt", dump, sizeof(dump));
    GLUON_ASSERT(!crash_guard_has_crash(dir, k_crashed_process));

    /* The folder itself as a link, and no folder. */
    snprintf(path, sizeof(path), "%s/linked", dir);
    GLUON_ASSERT(symlink(real, path) == 0);
    GLUON_ASSERT(!crash_guard_has_crash(path, k_crashed_process));
    GLUON_ASSERT(!crash_guard_has_crash("/nonexistent/dumps", k_crashed_process));
    remove_dir_files(dir);
    remove_dir_files(real);
}

static CrashGuardKey guard_key(void) {
    return (CrashGuardKey){.steamclient_uuid = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
                           .reference_build = "1000",
                           .enabler_uuid = "11111111-2222-3333-4444-555555555555"};
}

/* A record and a dumps folder, with processes that are not running. */
typedef struct {
    char dir[sizeof(GLUON_TEST_TMP "/guard-test.XXXXXX")];
    char record[256];
    uint32_t next_pid;
} GuardFixture;

static void guard_setup(GuardFixture *g) {
    memcpy(g->dir, GLUON_TEST_TMP "/guard-test.XXXXXX", sizeof(g->dir));
    make_dumps_dir(g->dir);
    snprintf(g->record, sizeof(g->record), "%s/record", g->dir);
    g->next_pid = 90000000;
}

/* One start of Steam: whether it may hook. crash leaves a crash dump of it behind. */
static bool guard_start(GuardFixture *g, const CrashGuardKey *key, bool crash) {
    CrashGuardProcess self = {.pid = g->next_pid++, .start = 1000000};
    bool admitted = crash_guard_decide(g->record, g->dir, key, self);
    if (admitted) crash_guard_record_attempt(g->record, g->dir, key, self);
    if (crash) {
        uint8_t dump[DUMP_BYTES];
        make_dump(dump, self, 16, true);
        char name[32];
        snprintf(name, sizeof(name), "crash_%u.dmp", self.pid);
        write_dump(g->dir, name, dump, sizeof(dump));
    }
    return admitted;
}

static void test_crash_guard_refuses_after_two_crashed_attempts_in_a_row(void) {
    GuardFixture g;
    guard_setup(&g);
    CrashGuardKey key = guard_key();
    GLUON_ASSERT(guard_start(&g, &key, true));
    GLUON_ASSERT(guard_start(&g, &key, true)); /* one crash can be Steam's own */
    GLUON_ASSERT(!crash_guard_refused(g.record, &key));
    GLUON_ASSERT(!guard_start(&g, &key, false));
    /* What the processes that only follow steam_osx's decision read. */
    GLUON_ASSERT(crash_guard_refused(g.record, &key));
    CrashGuardKey other = key;
    other.enabler_uuid[0] = '9';
    GLUON_ASSERT(!crash_guard_refused(g.record, &other));
    GLUON_ASSERT(!crash_guard_refused("/nonexistent/record", &key));
    GLUON_ASSERT(!guard_start(&g, &key, false)); /* it stays refused: a refused start is no attempt */
    remove_dir_files(g.dir);
}

static void test_crash_guard_forgets_a_crash_after_an_attempt_without_one(void) {
    GuardFixture g;
    guard_setup(&g);
    CrashGuardKey key = guard_key();
    GLUON_ASSERT(guard_start(&g, &key, true));
    GLUON_ASSERT(guard_start(&g, &key, false));
    GLUON_ASSERT(guard_start(&g, &key, true));
    GLUON_ASSERT(guard_start(&g, &key, false));
    GLUON_ASSERT(guard_start(&g, &key, false));
    remove_dir_files(g.dir);
}

/* A start that exits before it hooks, such as a client that updates itself and restarts, takes the verdict on the
 * attempt before it and is none of its own. */
static void test_crash_guard_counts_no_start_that_hooked_nothing(void) {
    GuardFixture g;
    guard_setup(&g);
    CrashGuardKey key = guard_key();
    CrashGuardProcess unhooked = {.pid = 90000300, .start = 1000000};
    GLUON_ASSERT(guard_start(&g, &key, true));
    GLUON_ASSERT(crash_guard_decide(g.record, g.dir, &key, unhooked));
    GLUON_ASSERT(guard_start(&g, &key, true));
    GLUON_ASSERT(!guard_start(&g, &key, false));
    remove_dir_files(g.dir);
}

/* A restart that overlaps: the new process decides while the old one, which did not crash, still runs, and hooks once
 * the old one is gone. */
static void test_crash_guard_judges_an_attempt_that_ended_before_the_next_one_hooked(void) {
    GuardFixture g;
    guard_setup(&g);
    CrashGuardKey key = guard_key();
    GLUON_ASSERT(guard_start(&g, &key, true));
    GLUON_ASSERT(guard_start(&g, &key, false)); /* its attempt is not judged yet */
    CrashGuardProcess next = {.pid = 90000400, .start = 1000000};
    crash_guard_record_attempt(g.record, g.dir, &key, next);
    uint8_t dump[DUMP_BYTES];
    make_dump(dump, next, 16, true);
    write_dump(g.dir, "crash_next.dmp", dump, sizeof(dump));
    GLUON_ASSERT(guard_start(&g, &key, false)); /* one crash since the clean attempt, not two */
    remove_dir_files(g.dir);
}

static void test_crash_guard_starts_over_for_another_build_reference_or_enabler(void) {
    for (int changed = 0; changed < 3; changed++) {
        GuardFixture g;
        guard_setup(&g);
        CrashGuardKey key = guard_key();
        GLUON_ASSERT(guard_start(&g, &key, true));
        GLUON_ASSERT(guard_start(&g, &key, true));
        GLUON_ASSERT(!guard_start(&g, &key, false));
        char *part = changed == 0 ? key.steamclient_uuid : changed == 1 ? key.reference_build : key.enabler_uuid;
        part[0] = '9';
        GLUON_ASSERT(guard_start(&g, &key, true));
        GLUON_ASSERT(guard_start(&g, &key, true));
        GLUON_ASSERT(!guard_start(&g, &key, false));
        remove_dir_files(g.dir);
    }
}

static void test_crash_guard_survives_a_bad_record(void) {
    GuardFixture g;
    guard_setup(&g);
    CrashGuardKey key = guard_key();
    static const char *const k_records[] = {"", "garbage", "gluon-crash-guard 1\nA B C 9\n"};
    for (size_t i = 0; i < sizeof(k_records) / sizeof(k_records[0]); i++) {
        write_bytes(g.record, k_records[i], strlen(k_records[i]));
        GLUON_ASSERT(guard_start(&g, &key, false));
    }
    /* A record that cannot be written keeps nobody out. */
    CrashGuardProcess self = {.pid = 90000100, .start = 1000000};
    GLUON_ASSERT(crash_guard_decide("/nonexistent/record", g.dir, &key, self));
    crash_guard_record_attempt("/nonexistent/record", g.dir, &key, self);
    remove_dir_files(g.dir);
}

static void test_crash_guard_leaves_the_record_of_a_running_process(void) {
    GuardFixture g;
    guard_setup(&g);
    CrashGuardKey key = guard_key();
    CrashGuardProcess running;
    GLUON_ASSERT(crash_guard_current_process(&running));
    GLUON_ASSERT(running.pid == (uint32_t)getpid() && running.start != 0);
    GLUON_ASSERT(crash_guard_decide(g.record, g.dir, &key, running));
    crash_guard_record_attempt(g.record, g.dir, &key, running);
    size_t len = 0;
    char *before = enabler_read_file_bounded(g.record, 4096, &len);
    GLUON_ASSERT(before != NULL);

    /* A second process while the first runs, such as one that hands a steam:// URL to it. */
    CrashGuardProcess second = {.pid = 90000200, .start = 1000000};
    GLUON_ASSERT(crash_guard_decide(g.record, g.dir, &key, second));
    crash_guard_record_attempt(g.record, g.dir, &key, second);
    char *after = enabler_read_file_bounded(g.record, 4096, &len);
    GLUON_ASSERT(after != NULL && strcmp(before, after) == 0);
    free(before);
    free(after);
    remove_dir_files(g.dir);
}

static void test_macho_file_arm64_uuid(void) {
    char tmp_dir[] = GLUON_TEST_TMP "/macho-test.XXXXXX";
    GLUON_ASSERT(mkdtemp(tmp_dir) != NULL);
    char path[256];
    snprintf(path, sizeof(path), "%s/fat.dylib", tmp_dir);

    /* x86_64 slice first, then the arm64 slice, as in a universal binary. */
    uint8_t file[0x400];
    memset(file, 0, sizeof(file));
    const cpu_type_t both[] = {CPU_TYPE_X86_64, CPU_TYPE_ARM64};
    uint8_t head[FILE_HEAD_FIXTURE_BYTES];
    fake_fat(head, both, 2);
    memcpy(file, head, sizeof(struct fat_header) + 2 * sizeof(struct fat_arch));
    uint8_t x86_uuid[16] = {0xEE};
    fake_macho(file + 0x100, CPU_TYPE_X86_64, x86_uuid, 0);
    fake_macho(file + 0x200, CPU_TYPE_ARM64, k_uuid_a, 0);
    write_bytes(path, file, sizeof(file));

    MachoUuid uuid;
    GLUON_ASSERT(macho_file_arm64_uuid(path, &uuid));
    GLUON_ASSERT(memcmp(uuid.bytes, k_uuid_a, sizeof(k_uuid_a)) == 0);

    uint8_t thin[FAKE_IMAGE_BYTES];
    size_t len = fake_macho(thin, CPU_TYPE_ARM64, k_uuid_a, 0);
    write_bytes(path, thin, len);
    GLUON_ASSERT(macho_file_arm64_uuid(path, &uuid));

    len = fake_macho(thin, CPU_TYPE_X86_64, k_uuid_a, 0);
    write_bytes(path, thin, len);
    GLUON_ASSERT(!macho_file_arm64_uuid(path, &uuid));

    write_bytes(path, "not a Mach-O file", 17);
    GLUON_ASSERT(!macho_file_arm64_uuid(path, &uuid));
    unlink(path);
    GLUON_ASSERT(!macho_file_arm64_uuid(path, &uuid));
    rmdir(tmp_dir);
}

/* Replaces the string value of key in json, a heap string it may move. */
static char *replace_string_value(char *json, const char *key, const char *value) {
    char quoted[64];
    snprintf(quoted, sizeof(quoted), "\"%s\"", key);
    char *hit = strstr(json, quoted);
    GLUON_ASSERT(hit != NULL);
    char *open_quote = strchr(hit + strlen(quoted), '"');
    GLUON_ASSERT(open_quote != NULL);
    char *close_quote = strchr(open_quote + 1, '"');
    GLUON_ASSERT(close_quote != NULL);
    size_t cap = strlen(json) + strlen(value) + 1;
    char *out = malloc(cap);
    GLUON_ASSERT(out != NULL);
    snprintf(out, cap, "%.*s%s%s", (int)(open_quote + 1 - json), json, value, close_quote);
    free(json);
    return out;
}

/* The shipped anchor file with its steamclient_uuid and steam_build replaced, written as name in dir. */
static void write_anchor_variant(const char *dir, const char *name, const char *uuid_text, const char *build) {
    char *json = read_shipped_anchor_file();
    GLUON_ASSERT(json != NULL);
    json = replace_string_value(json, "steamclient_uuid", uuid_text);
    json = replace_string_value(json, "steam_build", build);
    char path[256];
    snprintf(path, sizeof(path), "%s/%s", dir, name);
    write_bytes(path, json, strlen(json));
    free(json);
}

static void remove_dir_files(const char *dir) {
    DIR *d = opendir(dir);
    GLUON_ASSERT(d != NULL);
    struct dirent *e;
    while ((e = readdir(d)) != NULL) {
        char path[512];
        snprintf(path, sizeof(path), "%s/%s", dir, e->d_name);
        unlink(path);
    }
    closedir(d);
    rmdir(dir);
}

static void test_anchor_db_loads_the_newest_build_as_the_reference(void) {
    char dir[] = GLUON_TEST_TMP "/reference-test.XXXXXX";
    GLUON_ASSERT(mkdtemp(dir) != NULL);
    const char *older_uuid = "11111111-2222-3333-4444-555555555555";
    /* The newest build wins by its number, whatever the files are called. */
    const char *newest_uuid = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE";
    write_anchor_variant(dir, "a-newest.json", newest_uuid, "9999999999");
    write_anchor_variant(dir, "z-older.json", older_uuid, "1000");
    char other[512];
    snprintf(other, sizeof(other), "%s/zz-broken.json", dir);
    write_bytes(other, "{ not json", 10);
    snprintf(other, sizeof(other), "%s/notes.txt", dir);
    write_bytes(other, "ignored", 7);

    AnchorDB db;
    char err[192];
    GLUON_ASSERT(anchor_db_load_reference(dir, &db, err, sizeof(err)));
    GLUON_ASSERT(db.loaded);
    GLUON_ASSERT(strcmp(db.steam_build, "9999999999") == 0);

    /* Two files of one build: the last in name order, on every run. */
    write_anchor_variant(dir, "b-newest.json", older_uuid, "9999999999");
    GLUON_ASSERT(anchor_db_load_reference(dir, &db, err, sizeof(err)));
    MachoUuid expected;
    GLUON_ASSERT(macho_uuid_parse(older_uuid, &expected));
    GLUON_ASSERT(macho_uuid_equal(&db.steamclient_uuid, &expected));
    remove_dir_files(dir);
}

/* A file an earlier Gluon left in the folder is passed over, newer build or not, and is no error. */
static void test_anchor_db_passes_over_a_file_of_an_older_schema(void) {
    char dir[] = GLUON_TEST_TMP "/schema-test.XXXXXX";
    GLUON_ASSERT(mkdtemp(dir) != NULL);
    write_anchor_variant(dir, "old.json", "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", "9999999999");
    char path[512];
    snprintf(path, sizeof(path), "%s/old.json", dir);
    char *old = enabler_read_file_bounded(path, 1024 * 1024, NULL);
    GLUON_ASSERT(old != NULL);
    char *hit = strstr(old, "\"schema_version\": 6");
    GLUON_ASSERT(hit != NULL);
    hit[strlen("\"schema_version\": 6") - 1] = '5';
    write_bytes(path, old, strlen(old));
    free(old);
    write_anchor_variant(dir, "shipped.json", "11111111-2222-3333-4444-555555555555", "1000");

    AnchorDB db;
    char err[192] = "";
    GLUON_ASSERT(anchor_db_load_reference(dir, &db, err, sizeof(err)));
    GLUON_ASSERT(strcmp(db.steam_build, "1000") == 0 && err[0] == '\0');
    remove_dir_files(dir);
}

static void test_anchor_db_without_a_usable_file_loads_nothing(void) {
    char dir[] = GLUON_TEST_TMP "/empty-test.XXXXXX";
    GLUON_ASSERT(mkdtemp(dir) != NULL);
    char broken[512];
    snprintf(broken, sizeof(broken), "%s/broken.json", dir);
    write_bytes(broken, "{ not json", 10);
    AnchorDB db;
    char err[192];
    GLUON_ASSERT(!anchor_db_load_reference(dir, &db, err, sizeof(err)));
    GLUON_ASSERT(!db.loaded);
    GLUON_ASSERT(strstr(err, dir) != NULL);
    remove_dir_files(dir);
}

/* A build label orders the reference files, so it is a number. */
static void test_anchor_db_rejects_a_build_label_that_is_not_a_number(void) {
    char *json = read_shipped_anchor_file();
    GLUON_ASSERT(json != NULL);
    assert_key_value_rejected(json, "steam_build", "\"1000-beta\"");
    free(json);
}

static void test_steam_build_is_tested_only_on_the_reference_binary(void) {
    AnchorDB db;
    load_shipped_anchors(&db);
    MachoUuid tested = db.steamclient_uuid, other;
    char tested_text[MACHO_UUID_TEXT_BYTES];
    macho_uuid_format(&tested, tested_text);
    GLUON_ASSERT(macho_uuid_parse("AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", &other));

    EnablerSteamBuild build;
    enabler_steam_build_identify(&build, &db, &tested);
    GLUON_ASSERT(build.tested);
    GLUON_ASSERT(strcmp(build.reference_build, db.steam_build) == 0);
    GLUON_ASSERT(strcmp(build.steamclient_uuid, tested_text) == 0);

    enabler_steam_build_identify(&build, &db, &other);
    GLUON_ASSERT(!build.tested);
    GLUON_ASSERT(strcmp(build.reference_build, db.steam_build) == 0);
    GLUON_ASSERT(strcmp(build.steamclient_uuid, "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE") == 0);

    /* A binary that cannot be identified is not a tested one. */
    enabler_steam_build_identify(&build, &db, NULL);
    GLUON_ASSERT(!build.tested);
    GLUON_ASSERT(strcmp(build.steamclient_uuid, "") == 0);

    AnchorDB none = {0};
    enabler_steam_build_identify(&build, &none, &tested);
    GLUON_ASSERT(!build.tested);
    GLUON_ASSERT(strcmp(build.reference_build, "") == 0);
}

static void test_anchor_db_ignores_the_removed_webpatch_files_key(void) {
    char *json = read_shipped_anchor_file();
    GLUON_ASSERT(json != NULL);
    char *webpatch = strstr(json, "\"webpatch\": {");
    GLUON_ASSERT(webpatch != NULL);
    char *brace = strchr(webpatch, '{') + 1;
    char *text = NULL;
    GLUON_ASSERT(asprintf(&text, "%.*s\"files\": [\"sp.js\"],%s", (int)(brace - json), json, brace) > 0);
    AnchorDB db;
    char err[192];
    GLUON_ASSERT(anchor_db_parse_json(text, &db, err, sizeof(err)));
    GLUON_ASSERT(db.webpatch_anchor_count == 3);
    free(text);
    free(json);
}

static void test_anchor_db_rejects_old_schema_and_bad_uuid(void) {
    char *json = read_shipped_anchor_file();
    GLUON_ASSERT(json != NULL);
    AnchorDB db;
    char err[192];

    char *old = strdup(json);
    GLUON_ASSERT(old != NULL);
    char *hit = strstr(old, "\"schema_version\": 6");
    GLUON_ASSERT(hit != NULL);
    hit[strlen("\"schema_version\": 6") - 1] = '5';
    GLUON_ASSERT(!anchor_db_parse_json(old, &db, err, sizeof(err)));
    GLUON_ASSERT(strstr(err, "schema_version") != NULL);
    free(old);

    const char *bad_values[] = {"\"4313D74A-9684-3612-97C2-2C05A01D8ED\"", "\"4313D74A-9684-3612-97C2-2C05A01D8EDG\"",
                                "\"\"", "17"};
    for (size_t i = 0; i < sizeof(bad_values) / sizeof(bad_values[0]); i++) {
        assert_key_value_rejected(json, "steamclient_uuid", bad_values[i]);
    }

    char *missing = strdup(json);
    GLUON_ASSERT(missing != NULL);
    hit = strstr(missing, "\"steamclient_uuid\"");
    GLUON_ASSERT(hit != NULL);
    memcpy(hit, "\"steamclient_uuix\"", strlen("\"steamclient_uuid\""));
    GLUON_ASSERT(!anchor_db_parse_json(missing, &db, err, sizeof(err)));
    GLUON_ASSERT(strstr(err, "steamclient_uuid") != NULL);
    free(missing);
    free(json);
}

static void test_config_resolves_steamclient_path(void) {
    EnablerConfig cfg;
    setenv("GLUON_STEAM_SUPPORT", "/Users/u/Library/Application Support/Steam", 1);
    const char *expected =
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib";

    enabler_config_load(&cfg, "/Applications/Other/Steam.AppBundle/Steam/Contents/MacOS/steam_osx");
    GLUON_ASSERT(strcmp(cfg.steamclient_path,
                        "/Applications/Other/Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib") == 0);
    enabler_config_load(&cfg, "/Applications/Other/Steam.AppBundle/Steam/Contents/Frameworks/Steam Helper.app/Contents/"
                              "MacOS/Steam Helper");
    GLUON_ASSERT(strcmp(cfg.steamclient_path,
                        "/Applications/Other/Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib") == 0);

    enabler_config_load(&cfg, "/usr/bin/true");
    GLUON_ASSERT(strcmp(cfg.steamclient_path, expected) == 0);
    enabler_config_load(&cfg, NULL);
    GLUON_ASSERT(strcmp(cfg.steamclient_path, expected) == 0);
    GLUON_ASSERT(!cfg.build.tested && cfg.build.reference_build[0] == '\0');
    unsetenv("GLUON_STEAM_SUPPORT");
}

static void test_config_disable_list(void) {
    EnablerConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    snprintf(cfg.disable_list, sizeof(cfg.disable_list), "webpatch, terminate_fallback");
    GLUON_ASSERT(enabler_config_is_disabled(&cfg, "webpatch"));
    GLUON_ASSERT(enabler_config_is_disabled(&cfg, "terminate_fallback"));
    GLUON_ASSERT(!enabler_config_is_disabled(&cfg, "compat_enable"));
}

static void test_process_classification(void) {
    char *url_argv[] = {"steam_osx", "steam://rungameid/275390", NULL};
    char *shutdown_argv[] = {"steam_osx", "-shutdown", NULL};
    char *plain_argv[] = {"steam_osx", NULL};
    char *helper_argv[] = {"Steam Helper", NULL};
    char *renderer_argv[] = {"Steam Helper", "--type=renderer", NULL};
    GLUON_ASSERT(enabler_classify_process(
                     "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx", 2,
                     url_argv) == ROLE_STEAM_OSX);
    GLUON_ASSERT(enabler_classify_process("/Applications/Steam.app/Contents/MacOS/steam_osx", 2, url_argv) ==
                 ROLE_IGNORE);
    GLUON_ASSERT(enabler_classify_process("/Applications/Steam.app/Contents/MacOS/steam_osx", 2, shutdown_argv) ==
                 ROLE_IGNORE);
    GLUON_ASSERT(enabler_classify_process(
                     "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx", 2,
                     shutdown_argv) == ROLE_IGNORE);
    GLUON_ASSERT(enabler_classify_process("/Applications/Steam.app/Contents/MacOS/steam_osx", 1, plain_argv) ==
                 ROLE_STEAM_LAUNCHER);
    GLUON_ASSERT(enabler_classify_process("/tmp/Steam Helper", 1, helper_argv) == ROLE_STEAM_HELPER);
    GLUON_ASSERT(enabler_classify_process("/tmp/Steam Helper", 2, renderer_argv) == ROLE_IGNORE);
}

static void test_terminate_policy(void) {
    const char *rt_dir = "/Users/u/projects/gluon/dist/gluon";
    const char *steam_helper_chain[] = {
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/Steam Helper",
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"};
    GLUON_ASSERT(!terminate_is_safe_process_chain(steam_helper_chain, 2, rt_dir));

    const char *dev_shell_chain[] = {"/Users/u/projects/gluon/wine-test/bin/wine", "/bin/zsh"};
    GLUON_ASSERT(!terminate_is_safe_process_chain(dev_shell_chain, 2, rt_dir));

    const char *game_chain[] = {
        "/Users/u/Library/Application Support/Steam/steamapps/common/Guacamelee/game.exe",
        "/Users/u/projects/gluon/dist/gluon/gluon",
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"};
    GLUON_ASSERT(terminate_is_safe_process_chain(game_chain, 3, rt_dir));

    const char *wineserver_chain[] = {
        "/Users/u/projects/gluon/dist/gluon/bin/wineserver",
        "/Users/u/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"};
    GLUON_ASSERT(terminate_is_safe_process_chain(wineserver_chain, 2, rt_dir));

    const char *unrelated_chain[] = {"/usr/bin/open", "/sbin/launchd"};
    GLUON_ASSERT(!terminate_is_safe_process_chain(unrelated_chain, 2, rt_dir));
}

static void test_read_fd_bounded(void) {
    char tmp_path[] = GLUON_TEST_TMP "/fd-test.XXXXXX";
    int fd = mkstemp(tmp_path);
    GLUON_ASSERT(fd >= 0);
    unlink(tmp_path);
    GLUON_ASSERT(write(fd, "hello-enabler", 13) == 13);
    lseek(fd, 0, SEEK_SET);
    size_t read_len = 0;
    char *fd_buf = enabler_read_fd_bounded(fd, 64, &read_len);
    GLUON_ASSERT(fd_buf != NULL && read_len == 13 && strcmp(fd_buf, "hello-enabler") == 0);
    free(fd_buf);
    lseek(fd, 0, SEEK_SET);
    GLUON_ASSERT(enabler_read_fd_bounded(fd, 8, &read_len) == NULL);
    GLUON_ASSERT(lseek(fd, 0, SEEK_SET) == 0); /* fd still open */
    close(fd);
}

static void test_terminate_action_scan_window(void) {
    uint8_t cstr[64];
    memset(cstr, 0, sizeof(cstr));
    const char *step_str = "m_eCurStep >= k_EStepKillSoft && m_eCurStep <= k_EStepDone";
    memcpy(cstr + 1, step_str, strlen(step_str) + 1);
    uint64_t str_vm = 0x20001;

    uint32_t code[128];
    for (size_t i = 0; i < 128; i++) code[i] = 0xd503201fu; /* nop */
    uint64_t base = 0x10000;
    uint64_t action_vm = base + 10 * 4;
    uint64_t term_vm = base + 80 * 4;
    code[0] = 0xd10103ffu;
    code[1] = 0xa9014ff4u;
    code[2] = insn_adrp(0, base + 8, str_vm);
    code[3] = insn_add_imm(0, 0, (uint32_t)(str_vm & 0xfff));
    code[4] = insn_bl(base + 16, action_vm);
    code[5] = 0xd65f03c0u;

    code[10 + 47] = 0x5280fa08u;
    code[10 + 49] = insn_b(base + (10 + 49) * 4, term_vm);
    code[80] = 0xd10103ffu;
    code[81] = 0xa9014ff4u;
    code[82] = 0xd65f03c0u;

    uint8_t text_buf[sizeof(code)];
    encode_insns(code, sizeof(code) / 4, text_buf);
    MachoImage sc = {
        .text = text_buf,
        .text_size = sizeof(text_buf),
        .text_vmaddr = base,
        .cstring = cstr,
        .cstring_size = sizeof(cstr),
        .cstring_vmaddr = 0x20000,
        .slide = 0,
    };
    TerminateAnchor anchor = {
        .prologue_scan_back = 128,
        .step_scan_window = 200,
        .action_scan_window = 192,
        .kill_timeout_ms = 2000,
        .branch_lookahead = 16,
    };
    snprintf(anchor.string, sizeof(anchor.string), "%s", step_str);
    TerminateLoc loc;
    GLUON_ASSERT(steamclient_locate_terminate(&sc, &anchor, &loc) != NULL);
    anchor.action_scan_window = 200;
    GLUON_ASSERT(steamclient_locate_terminate(&sc, &anchor, &loc) == NULL);
    GLUON_ASSERT(loc.func_vm == term_vm);
}

/* steamclient's CEG stub and job, as build 1797451042 has them (fixture), in a synthetic image whose strings come
 * from the shipped anchor file. */
typedef struct {
    CegExtractAnchor anchor;
    MachoImage image;
    uint64_t stub_vm;
    uint32_t code[64];
    uint8_t text[64 * 4];
    uint8_t cstr[256];
} CegImage;

enum {
    CEG_TEXT_VM = 0x10000,
    CEG_CSTRING_VM = 0x20000,
    CEG_JOB_INDEX = 24,
    CEG_CTOR_INDEX = 48,
    CEG_HELPER_INDEX = 62
};

static void ceg_reencode(uint32_t *code, size_t at, uint64_t target) {
    reencode_adrp_add(code, CEG_TEXT_VM, at, target);
}

/* Re-encodes the fixture words after a test changed code[]. */
static void ceg_encode_text(CegImage *c) {
    encode_insns(c->code, 64, c->text);
}

static void build_ceg_image(CegImage *c, uint64_t job_stub_target) {
    AnchorDB db;
    load_shipped_anchors(&db);
    memset(c, 0, sizeof(*c));
    c->anchor = db.ceg_extract;

    size_t stub_len = strlen(c->anchor.stub_string) + 1;
    memcpy(c->cstr + 1, c->anchor.stub_string, stub_len);
    size_t job_len = strlen(c->anchor.job_string) + 1;
    memcpy(c->cstr + 1 + stub_len, c->anchor.job_string, job_len);
    memcpy(c->cstr + 1 + stub_len + job_len, c->anchor.ctor_string, strlen(c->anchor.ctor_string) + 1);
    uint64_t stub_str = CEG_CSTRING_VM + 1, job_str = CEG_CSTRING_VM + 1 + stub_len;
    uint64_t ctor_str = job_str + job_len;

    for (size_t i = 0; i < 64; i++) c->code[i] = 0xd503201fu; /* nop */
    memcpy(c->code, k_ceg_stub_insns, sizeof(k_ceg_stub_insns));
    ceg_reencode(c->code, CEG_STUB_STRING_ADRP, stub_str);
    memcpy(c->code + CEG_JOB_INDEX, k_ceg_job_insns, sizeof(k_ceg_job_insns));
    c->stub_vm = CEG_TEXT_VM;
    ceg_reencode(c->code, CEG_JOB_INDEX + CEG_JOB_STUB_ADRP, job_stub_target ? job_stub_target : c->stub_vm);
    ceg_reencode(c->code, CEG_JOB_INDEX + CEG_JOB_STRING_ADRP, job_str);
    /* The calls go to functions elsewhere in the image: the stub's error lookup and the GUID converter. */
    uint64_t helper_vm = CEG_TEXT_VM + CEG_HELPER_INDEX * 4;
    const size_t calls[] = {CEG_STUB_CALL, CEG_JOB_INDEX + CEG_JOB_DRM_BL, CEG_JOB_INDEX + CEG_JOB_SPLIT_BL,
                            CEG_JOB_INDEX + CEG_JOB_MERGE_BL};
    for (size_t i = 0; i < sizeof(calls) / sizeof(calls[0]); i++) {
        c->code[calls[i]] = insn_bl(CEG_TEXT_VM + calls[i] * 4, helper_vm);
    }
    memcpy(c->code + CEG_CTOR_INDEX, k_ceg_ctor_insns, sizeof(k_ceg_ctor_insns));
    ceg_reencode(c->code, CEG_CTOR_INDEX + CEG_CTOR_STRING_ADRP, ctor_str);

    ceg_encode_text(c);
    c->image = (MachoImage){.text = c->text,
                            .text_size = sizeof(c->text),
                            .text_vmaddr = CEG_TEXT_VM,
                            .cstring = c->cstr,
                            .cstring_size = sizeof(c->cstr),
                            .cstring_vmaddr = CEG_CSTRING_VM};
}

static void test_locate_ceg_extract_finds_the_stub_the_job_runs(void) {
    static CegImage c;
    build_ceg_image(&c, 0);
    CegExtractLoc loc;
    GLUON_ASSERT(steamclient_locate_ceg_extract(&c.image, &c.anchor, &loc) == NULL);
    GLUON_ASSERT(loc.stub_vm == c.stub_vm);
    /* Every offset is read from the code: the stub, the job and its constructor. */
    GLUON_ASSERT(loc.path_offset == 480 && loc.appid_offset == 372);
    GLUON_ASSERT(loc.guid_drm_offset == 432 && loc.guid_split_offset == 448 && loc.guid_merge_offset == 464);
    GLUON_ASSERT(loc.flags_offset == 400);
}

/* Runs the locator on the image after code[at] was replaced by insn. */
static const char *locate_ceg_with(CegImage *c, size_t at, uint32_t insn, CegExtractLoc *loc) {
    build_ceg_image(c, 0);
    c->code[at] = insn;
    ceg_encode_text(c);
    return steamclient_locate_ceg_extract(&c->image, &c->anchor, loc);
}

static void test_locate_ceg_extract_rejects_ambiguous_or_missing_stub_loads(void) {
    static CegImage c;
    CegExtractLoc loc;
    /* Words of the stub fixture: before its first call (7, 9), the two loads, and a spare after its return. */
    const size_t path_load = 8, appid_load = 10, before_call = 9, before_call_2 = 7, spare = 18;

    /* Two different path loads from the object, one through a copy of it. */
    GLUON_ASSERT(failed_with(locate_ceg_with(&c, before_call, insn_ldr(true, 9, 19, 0x1e8), &loc),
                             "stub path load is ambiguous"));
    GLUON_ASSERT(loc.stub_vm == 0);
    GLUON_ASSERT(failed_with(locate_ceg_with(&c, before_call_2, insn_ldr(false, 9, 0, 0x178), &loc),
                             "stub app id load is ambiguous"));
    /* The same offset twice is one field. */
    GLUON_ASSERT(locate_ceg_with(&c, before_call, insn_ldr(true, 9, 19, 0x1e0), &loc) == NULL);
    GLUON_ASSERT(loc.path_offset == 480);

    GLUON_ASSERT(failed_with(locate_ceg_with(&c, path_load, 0xd503201fu, &loc), "stub path load not found"));
    GLUON_ASSERT(failed_with(locate_ceg_with(&c, appid_load, 0xd503201fu, &loc), "stub app id load not found"));
    /* A register moved off the object no longer holds it. */
    GLUON_ASSERT(failed_with(locate_ceg_with(&c, before_call, 0x91002273u /* add x19, x19, #8 */, &loc),
                             "stub app id load not found"));
    /* A load from a register that never held the object. */
    GLUON_ASSERT(
        failed_with(locate_ceg_with(&c, path_load, insn_ldr(true, 8, 9, 0x1e0), &loc), "stub path load not found"));
    /* After a call x0 holds something else, and so does a register a load overwrote. */
    GLUON_ASSERT(locate_ceg_with(&c, spare, insn_ldr(false, 8, 0, 0x7c), &loc) == NULL);
    GLUON_ASSERT(locate_ceg_with(&c, spare, insn_ldr(false, 8, 19, 0x7c), &loc) == NULL);
    /* A byte load is not a field read. */
    GLUON_ASSERT(locate_ceg_with(&c, before_call, insn_ldrb(9, 19, 0x1e8), &loc) == NULL);
}

static void test_locate_ceg_extract_rejects_guid_offsets_that_are_not_three_in_a_row(void) {
    static CegImage c;
    CegExtractLoc loc;
    const size_t job = CEG_JOB_INDEX;

    GLUON_ASSERT(failed_with(locate_ceg_with(&c, job + CEG_JOB_SPLIT_ADD, insn_add_imm(0, 19, 0x1c8), &loc),
                             "job GUID offsets are not 16 bytes apart"));
    GLUON_ASSERT(failed_with(locate_ceg_with(&c, job + CEG_JOB_MERGE_ADD, insn_add_imm(0, 19, 0x1d0 - 16), &loc),
                             "job GUID offsets are not 16 bytes apart"));
    GLUON_ASSERT(failed_with(locate_ceg_with(&c, job + CEG_JOB_MERGE_ADD, 0xd503201fu, &loc),
                             "job does not convert exactly three GUIDs"));
    /* An address no call follows, and a fourth conversion. */
    GLUON_ASSERT(failed_with(locate_ceg_with(&c, job + 22, insn_add_imm(0, 19, 0x1e0), &loc),
                             "job GUID address is not passed to a call"));
    build_ceg_image(&c, 0);
    c.code[job + 22] = insn_add_imm(0, 19, 0x1e0);
    c.code[job + 23] = insn_bl(CEG_TEXT_VM + (job + 23) * 4, CEG_TEXT_VM + CEG_HELPER_INDEX * 4);
    ceg_encode_text(&c);
    GLUON_ASSERT(failed_with(steamclient_locate_ceg_extract(&c.image, &c.anchor, &loc),
                             "job does not convert exactly three GUIDs"));
    GLUON_ASSERT(failed_with(locate_ceg_with(&c, job + CEG_JOB_DRM_BL, 0xd503201fu, &loc),
                             "job GUID address is not passed to a call"));
    GLUON_ASSERT(
        failed_with(locate_ceg_with(&c, job + CEG_JOB_MERGE_BL,
                                    insn_bl(CEG_TEXT_VM + (job + CEG_JOB_MERGE_BL) * 4, CEG_TEXT_VM + 0x40), &loc),
                    "job GUID conversions call different functions"));
    /* The GUIDs need not sit at the offsets of this build, only three in a row. */
    build_ceg_image(&c, 0);
    c.code[job + CEG_JOB_DRM_ADD] = insn_add_imm(0, 20, 0x2b0);
    c.code[job + CEG_JOB_SPLIT_ADD] = insn_add_imm(0, 20, 0x2c0);
    c.code[job + CEG_JOB_MERGE_ADD] = insn_add_imm(0, 20, 0x2d0);
    ceg_encode_text(&c);
    GLUON_ASSERT(steamclient_locate_ceg_extract(&c.image, &c.anchor, &loc) == NULL);
    GLUON_ASSERT(loc.guid_drm_offset == 0x2b0 && loc.guid_split_offset == 0x2c0 && loc.guid_merge_offset == 0x2d0);
}

static void test_locate_ceg_extract_rejects_flag_stores_that_are_not_one_field(void) {
    static CegImage c;
    CegExtractLoc loc;
    const size_t compat_store = CEG_CTOR_INDEX + CEG_CTOR_COMPAT_STORE;

    /* The two constants stored at different offsets share no field. */
    GLUON_ASSERT(failed_with(locate_ceg_with(&c, compat_store, insn_str_w(8, 19, 0x194), &loc),
                             "constructor flag store not found"));
    /* Both constants stored at two offsets: the field cannot be told. */
    build_ceg_image(&c, 0);
    c.code[58] = 0x52801188u; /* mov w8, #0x8c */
    c.code[59] = insn_str_w(8, 19, 0x194);
    c.code[60] = 0x52800148u; /* mov w8, #0xa */
    c.code[61] = insn_str_w(8, 19, 0x194);
    ceg_encode_text(&c);
    GLUON_ASSERT(
        failed_with(steamclient_locate_ceg_extract(&c.image, &c.anchor, &loc), "constructor flag store is ambiguous"));

    build_ceg_image(&c, 0);
    c.anchor.compat_flags = 0x80;
    GLUON_ASSERT(
        failed_with(steamclient_locate_ceg_extract(&c.image, &c.anchor, &loc), "constructor flag store not found"));
    /* A constant the constructor never stores. */
    build_ceg_image(&c, 0);
    c.anchor.native_flags = 0x7e;
    GLUON_ASSERT(
        failed_with(steamclient_locate_ceg_extract(&c.image, &c.anchor, &loc), "constructor flag store not found"));
}

static void test_locate_ceg_extract_rejects_offsets_outside_the_job_object(void) {
    static CegImage c;
    CegExtractLoc loc;
    GLUON_ASSERT(failed_with(locate_ceg_with(&c, 8, insn_ldr(true, 8, 19, 32760), &loc), "job offset out of range"));

    /* Three GUIDs in a row, the last of them past the end of the allowed object. */
    build_ceg_image(&c, 0);
    c.code[CEG_JOB_INDEX + CEG_JOB_DRM_ADD] = insn_add_imm(0, 19, 0xfdf);
    c.code[CEG_JOB_INDEX + CEG_JOB_SPLIT_ADD] = insn_add_imm(0, 19, 0xfef);
    c.code[CEG_JOB_INDEX + CEG_JOB_MERGE_ADD] = insn_add_imm(0, 19, 0xfff);
    ceg_encode_text(&c);
    GLUON_ASSERT(failed_with(steamclient_locate_ceg_extract(&c.image, &c.anchor, &loc), "job offset out of range"));
}

static void test_locate_ceg_extract_rejects_code_that_differs_from_the_anchor_file(void) {
    static CegImage c;
    CegExtractLoc loc;

    /* A job that runs some other function is not the one whose step is the stub. */
    build_ceg_image(&c, CEG_TEXT_VM + 0x40);
    GLUON_ASSERT(failed_with(steamclient_locate_ceg_extract(&c.image, &c.anchor, &loc), "job does not run the stub"));
}

static void test_ceg_guids_parse_needs_drm_and_split(void) {
    uint8_t file[3 * CEG_GUID_BYTES];
    for (size_t i = 0; i < sizeof(file); i++) file[i] = (uint8_t)(i + 1);
    CegGuids guids;
    GLUON_ASSERT(ceg_guids_parse(file, sizeof(file), &guids));
    GLUON_ASSERT(guids.drm[0] == 1 && guids.split[0] == 17 && guids.merge[15] == 48);

    memset(file + 2 * CEG_GUID_BYTES, 0, CEG_GUID_BYTES); /* no merge GUID: still usable */
    GLUON_ASSERT(ceg_guids_parse(file, sizeof(file), &guids));
    GLUON_ASSERT(!ceg_guids_parse(file, sizeof(file) - 1, &guids));

    memset(file + CEG_GUID_BYTES, 0, CEG_GUID_BYTES); /* no split GUID */
    GLUON_ASSERT(!ceg_guids_parse(file, sizeof(file), &guids));
    GLUON_ASSERT(guids.drm[0] == 0);
    memset(file, 0, sizeof(file));
    file[CEG_GUID_BYTES] = 1; /* no drm GUID */
    GLUON_ASSERT(!ceg_guids_parse(file, sizeof(file), &guids));
}

static void test_ceg_paths(void) {
    char out[256];
    const char *exe = "/Volumes/Games/SteamLibrary/steamapps/common/Just Cause 2/JustCause2.exe";
    GLUON_ASSERT(ceg_guids_file_path(exe, out, sizeof(out)));
    GLUON_ASSERT(strcmp(out, "/Volumes/Games/SteamLibrary/steamapps/common/Just Cause 2/JustCause2.exe.guids") == 0);
    GLUON_ASSERT(!ceg_guids_file_path(exe, out, 20));

    GLUON_ASSERT(ceg_compat_data_path(exe, 8190, out, sizeof(out)));
    GLUON_ASSERT(strcmp(out, "/Volumes/Games/SteamLibrary/steamapps/compatdata/8190") == 0);
    GLUON_ASSERT(ceg_compat_data_path("/a/steamapps/common/x/steamapps/common/g/g.exe", 1, out, sizeof(out)));
    GLUON_ASSERT(strcmp(out, "/a/steamapps/common/x/steamapps/compatdata/1") == 0);
    GLUON_ASSERT(!ceg_compat_data_path("/Users/me/Games/game.exe", 8190, out, sizeof(out)));
}

/* steamservice's module manager as build 1797451042 has it (fixture), with the shipped anchor file's strings. */
typedef struct {
    CegServicecallAnchor anchor;
    MachoImage image;
    uint64_t add_vm, call_vm, allocator_vm, work_vm;
    uint32_t code[64];
    uint8_t text[64 * 4];
    uint8_t cstr[256];
} SvcImage;

enum {
    SVC_TEXT_VM = 0x10000,
    SVC_CSTRING_VM = 0x20000,
    SVC_CALL_INDEX = 16,
    SVC_WORK_INDEX = 36,
    SVC_ALLOCATOR_INDEX = 56,
};

static void build_svc_image(SvcImage *c) {
    AnchorDB db;
    load_shipped_anchors(&db);
    memset(c, 0, sizeof(*c));
    c->anchor = db.ceg_servicecall;
    size_t add_len = strlen(c->anchor.add_string) + 1;
    memcpy(c->cstr + 1, c->anchor.add_string, add_len);
    size_t call_len = strlen(c->anchor.call_string) + 1;
    memcpy(c->cstr + 1 + add_len, c->anchor.call_string, call_len);
    memcpy(c->cstr + 1 + add_len + call_len, c->anchor.work_item_string, strlen(c->anchor.work_item_string) + 1);
    uint64_t add_str = SVC_CSTRING_VM + 1, call_str = SVC_CSTRING_VM + 1 + add_len;
    uint64_t work_str = call_str + call_len;

    for (size_t i = 0; i < 64; i++) c->code[i] = 0xd503201fu; /* nop */
    memcpy(c->code, k_svc_add_insns, sizeof(k_svc_add_insns));
    memcpy(c->code + SVC_CALL_INDEX, k_svc_call_insns, sizeof(k_svc_call_insns));
    c->add_vm = SVC_TEXT_VM;
    c->call_vm = SVC_TEXT_VM + SVC_CALL_INDEX * 4;
    c->allocator_vm = SVC_TEXT_VM + SVC_ALLOCATOR_INDEX * 4;
    c->code[SVC_ALLOCATOR_INDEX] = 0xd65f03c0u; /* ret */
    size_t at = SVC_CALL_INDEX + SVC_CALL_ALLOCATOR_BL;
    c->code[at] = insn_bl(SVC_TEXT_VM + at * 4, c->allocator_vm);
    uint32_t *add_adrp = c->code + SVC_ADD_STRING_ADRP;
    add_adrp[0] = insn_adrp(2, SVC_TEXT_VM + SVC_ADD_STRING_ADRP * 4, add_str & ~0xfffULL);
    add_adrp[1] = insn_add_imm(2, 2, (uint32_t)(add_str & 0xfff));
    at = SVC_CALL_INDEX + SVC_CALL_STRING_ADRP;
    c->code[at] = insn_adrp(2, SVC_TEXT_VM + at * 4, call_str & ~0xfffULL);
    c->code[at + 1] = insn_add_imm(2, 2, (uint32_t)(call_str & 0xfff));
    memcpy(c->code + SVC_WORK_INDEX, k_svc_work_insns, sizeof(k_svc_work_insns));
    at = SVC_WORK_INDEX + SVC_WORK_STRING_ADRP;
    c->code[at] = insn_adrp(0, SVC_TEXT_VM + at * 4, work_str & ~0xfffULL);
    c->code[at + 1] = insn_add_imm(0, 0, (uint32_t)(work_str & 0xfff));
    at = SVC_WORK_INDEX + SVC_WORK_CALL_BL;
    c->code[at] = insn_bl(SVC_TEXT_VM + at * 4, c->call_vm);
    c->work_vm = SVC_TEXT_VM + (SVC_WORK_INDEX + 3) * 4;

    encode_insns(c->code, 64, c->text);
    c->image = (MachoImage){.text = c->text,
                            .text_size = sizeof(c->text),
                            .text_vmaddr = SVC_TEXT_VM,
                            .cstring = c->cstr,
                            .cstring_size = sizeof(c->cstr),
                            .cstring_vmaddr = SVC_CSTRING_VM};
}

static void test_locate_ceg_servicecall_finds_the_module_manager(void) {
    static SvcImage c;
    build_svc_image(&c);
    CegServicecallLoc loc;
    GLUON_ASSERT(steamservice_locate_ceg_servicecall(&c.image, &c.anchor, &loc) == NULL);
    GLUON_ASSERT(loc.add_vm == c.add_vm && loc.call_vm == c.call_vm && loc.allocator_vm == c.allocator_vm);
    GLUON_ASSERT(loc.work_vm == c.work_vm);
}

static void test_locate_ceg_servicecall_rejects_code_that_differs_from_the_anchor_file(void) {
    static SvcImage c;
    CegServicecallLoc loc;
    build_svc_image(&c);
    c.anchor.out_arg_offset += 4;
    GLUON_ASSERT(failed_with(steamservice_locate_ceg_servicecall(&c.image, &c.anchor, &loc),
                             "CallFunction does not read its stack arguments"));
    GLUON_ASSERT(loc.call_vm == 0);
    build_svc_image(&c);
    c.anchor.alloc_slot_offset = 0x18;
    GLUON_ASSERT(failed_with(steamservice_locate_ceg_servicecall(&c.image, &c.anchor, &loc),
                             "CallFunction does not allocate through the allocator slot"));
    build_svc_image(&c);
    c.anchor.result_too_large = 14;
    GLUON_ASSERT(failed_with(steamservice_locate_ceg_servicecall(&c.image, &c.anchor, &loc),
                             "CallFunction does not use the result codes"));
    build_svc_image(&c);
    c.anchor.compat_call_bit = 2;
    GLUON_ASSERT(failed_with(steamservice_locate_ceg_servicecall(&c.image, &c.anchor, &loc),
                             "ThreadProcess does not route calls by the compatibility-tool bit"));
    build_svc_image(&c);
    c.anchor.work_flags_offset += 4;
    GLUON_ASSERT(failed_with(steamservice_locate_ceg_servicecall(&c.image, &c.anchor, &loc),
                             "ThreadProcess does not route calls by the compatibility-tool bit"));
}

static void test_ceg_servicecall_helpers(void) {
    const uint8_t pe[] = {'M', 'Z', 0x90, 0};
    const uint8_t macho[] = {0xcf, 0xfa, 0xed, 0xfe};
    GLUON_ASSERT(ceg_is_windows_module(pe, sizeof(pe)));
    GLUON_ASSERT(!ceg_is_windows_module(macho, sizeof(macho)) && !ceg_is_windows_module(pe, 1));

    char path[128];
    GLUON_ASSERT(ceg_servicecall_file("/a/legacycompat", 778907949, "dll", path, sizeof(path)));
    GLUON_ASSERT(strcmp(path, "/a/legacycompat/servicecall_778907949.dll") == 0);
    GLUON_ASSERT(!ceg_servicecall_file("/a/legacycompat", 1, "out", path, 20));

    char args[CEG_RUNFUNC_ARGS][CEG_RUNFUNC_ARG_BYTES];
    ceg_runfunc_args(0x2e6d312d, 1, 70724, 32768, args);
    GLUON_ASSERT(strcmp(args[0], "778907949") == 0 && strcmp(args[1], "1") == 0);
    GLUON_ASSERT(strcmp(args[2], "70724") == 0 && strcmp(args[3], "32768") == 0);

    const CegCallResults results = {.result_ok = 1, .result_failed = 13, .result_too_large = 15};
    GLUON_ASSERT(ceg_servicecall_result(&results, true, 100, 100) == 1);
    GLUON_ASSERT(ceg_servicecall_result(&results, true, 0, 100) == 1);
    GLUON_ASSERT(ceg_servicecall_result(&results, true, 101, 100) == 15);
    GLUON_ASSERT(ceg_servicecall_result(&results, false, 10, 100) == 13);
    GLUON_ASSERT(ceg_servicecall_result(&results, true, -1, 100) == 13);
}

/* A Gluon tool folder whose `gluon` is a script: it records its arguments, working folder, environment and inherited
 * descriptors, and in "sleep" mode starts a child and waits, so the timeout has a process group to stop. */
static const char k_fake_launcher[] =
    "#!/bin/sh\n"
    "{ printf 'arg=%s\\n' \"$@\"; echo \"cwd=$(pwd -P)\"; echo \"appid=$SteamAppId\"; echo \"game=$SteamGameId\";\n"
    "  echo \"compat=$STEAM_COMPAT_DATA_PATH\"; echo \"install=$STEAM_COMPAT_INSTALL_PATH\";\n"
    "  echo \"inject=${STEAM_DYLD_INSERT_LIBRARIES-unset}\";\n"
    "  if [ -e /dev/fd/$CEG_TEST_FD ]; then echo leaked=yes; else echo leaked=no; fi; } > \"$CEG_TEST_DIR/out\"\n"
    "if [ \"$(cat \"$CEG_TEST_DIR/mode\")\" = sleep ]; then sleep 30 & echo $! > \"$CEG_TEST_DIR/child\"; wait; fi\n"
    "exit 0\n";

typedef struct {
    char dir[256];
    EnablerConfig cfg;
    CegGame game;
} CegRunFixture;

static void write_text(const char *path, const char *text, mode_t mode) {
    FILE *f = fopen(path, "w");
    GLUON_ASSERT(f != NULL);
    fputs(text, f);
    fclose(f);
    chmod(path, mode);
}

static void make_ceg_run_fixture(CegRunFixture *f, const char *mode) {
    memset(f, 0, sizeof(*f));
    char real_tmp[PATH_MAX];
    GLUON_ASSERT(realpath(GLUON_TEST_TMP, real_tmp) != NULL ||
                 (mkdir(GLUON_TEST_TMP, 0755) == 0 && realpath(GLUON_TEST_TMP, real_tmp)));
    snprintf(f->dir, sizeof(f->dir), "%s/ceg_run.XXXXXX", real_tmp);
    GLUON_ASSERT(mkdtemp(f->dir) != NULL);
    char path[PATH_MAX];
    const char *dirs[] = {"compat",
                          "compat/gluon_proton",
                          "support",
                          "support/legacycompat",
                          "lib",
                          "lib/steamapps",
                          "lib/steamapps/common",
                          "lib/steamapps/common/G"};
    for (size_t i = 0; i < sizeof(dirs) / sizeof(dirs[0]); i++) {
        snprintf(path, sizeof(path), "%s/%s", f->dir, dirs[i]);
        GLUON_ASSERT(mkdir(path, 0755) == 0);
    }
    snprintf(path, sizeof(path), "%s/compat/gluon_proton/gluon", f->dir);
    write_text(path, k_fake_launcher, 0755);
    snprintf(path, sizeof(path), "%s/support/legacycompat/SteamService.exe", f->dir);
    write_text(path, "MZ", 0644);
    snprintf(path, sizeof(path), "%s/mode", f->dir);
    write_text(path, mode, 0644);
    snprintf(f->cfg.compat_tools_dir, sizeof(f->cfg.compat_tools_dir), "%s/compat", f->dir);
    snprintf(f->cfg.app_support, sizeof(f->cfg.app_support), "%s/support", f->dir);
    f->game.appid = 8190;
    snprintf(f->game.exe, sizeof(f->game.exe), "%s/lib/steamapps/common/G/g.exe", f->dir);
    setenv("CEG_TEST_DIR", f->dir, 1);
}

static bool out_has(const CegRunFixture *f, const char *line) {
    char path[PATH_MAX];
    snprintf(path, sizeof(path), "%s/out", f->dir);
    char *text = enabler_read_file_bounded(path, 1 << 16, NULL);
    bool found = text && strstr(text, line) != NULL;
    free(text);
    return found;
}

static void test_ceg_run_runs_steamservice_like_a_compat_tool_launch(void) {
    CegRunFixture f;
    make_ceg_run_fixture(&f, "ok");
    char detail[256];
    GLUON_ASSERT(ceg_run_init(&f.cfg, detail, sizeof(detail)));
    int leak = open(f.game.exe, O_RDONLY | O_CREAT, 0644); /* inheritable on purpose */
    char fd_text[16];
    snprintf(fd_text, sizeof(fd_text), "%d", leak);
    setenv("CEG_TEST_FD", fd_text, 1);
    setenv("STEAM_DYLD_INSERT_LIBRARIES", "/x/libgluon_enabler.dylib", 1);

    const char *const args[] = {"/extractguids", f.game.exe};
    GLUON_ASSERT(ceg_run_steamservice(&f.game, args, 2));
    close(leak);
    unsetenv("STEAM_DYLD_INSERT_LIBRARIES");

    char line[PATH_MAX + 32];
    snprintf(line, sizeof(line), "arg=run\narg=%s/support/legacycompat/SteamService.exe\narg=/extractguids\n", f.dir);
    GLUON_ASSERT(out_has(&f, line));
    snprintf(line, sizeof(line), "cwd=%s/support\n", f.dir);
    GLUON_ASSERT(out_has(&f, line));
    GLUON_ASSERT(out_has(&f, "appid=8190\ngame=8190\n"));
    snprintf(line, sizeof(line), "compat=%s/lib/steamapps/compatdata/8190\n", f.dir);
    GLUON_ASSERT(out_has(&f, line));
    snprintf(line, sizeof(line), "install=%s/lib/steamapps/common/G\n", f.dir);
    GLUON_ASSERT(out_has(&f, line));
    GLUON_ASSERT(out_has(&f, "inject=unset\n"));
    GLUON_ASSERT(out_has(&f, "leaked=no\n"));
}

static void test_ceg_run_stops_the_whole_run_at_the_timeout(void) {
    CegRunFixture f;
    make_ceg_run_fixture(&f, "sleep");
    char detail[256];
    GLUON_ASSERT(ceg_run_init(&f.cfg, detail, sizeof(detail)));
    ceg_run_set_timeout_ms(1500);
    const char *const args[] = {"/runfunc", "1", "1", "1", "1"};
    GLUON_ASSERT(!ceg_run_steamservice(&f.game, args, 5));
    ceg_run_set_timeout_ms(90000);

    char path[PATH_MAX];
    snprintf(path, sizeof(path), "%s/child", f.dir);
    char *pid_text = enabler_read_file_bounded(path, 64, NULL);
    GLUON_ASSERT(pid_text != NULL);
    pid_t child = (pid_t)atoi(pid_text);
    free(pid_text);
    usleep(200 * 1000);
    GLUON_ASSERT(child > 0 && kill(child, 0) == -1); /* the launcher's child went with it */
}

static void test_ceg_run_refuses_a_game_outside_a_steam_library(void) {
    CegRunFixture f;
    make_ceg_run_fixture(&f, "ok");
    char detail[256];
    GLUON_ASSERT(ceg_run_init(&f.cfg, detail, sizeof(detail)));
    snprintf(f.game.exe, sizeof(f.game.exe), "%s/elsewhere/g.exe", f.dir);
    const char *const args[] = {"/extractguids", f.game.exe};
    GLUON_ASSERT(!ceg_run_steamservice(&f.game, args, 2));
}

int main(void) {
    GLUON_RUN_TEST(test_macho_cstring_lookup);
    GLUON_RUN_TEST(test_macho_adrp_xrefs_and_decode);
    GLUON_RUN_TEST(test_macho_image_refers_to_only_inside_the_window);
    GLUON_RUN_TEST(test_macho_adrp_clobber);
    GLUON_RUN_TEST(test_macho_prologue_skips_mid_sub_sp);
    GLUON_RUN_TEST(test_anchors_folder_holds_one_file_named_after_its_build);
    GLUON_RUN_TEST(test_anchor_db_valid_load);
    GLUON_RUN_TEST(test_anchor_db_missing_keys_and_arch);
    GLUON_RUN_TEST(test_anchor_db_error_messages_and_max_anchors);
    GLUON_RUN_TEST(test_anchor_db_unverified_layout_bounds);
    GLUON_RUN_TEST(test_large_anchor_json);
    GLUON_RUN_TEST(test_encodings_match_the_decoders);
    GLUON_RUN_TEST(test_locate_compat_enable_finds_function_flag_and_constructor);
    GLUON_RUN_TEST(test_locate_compat_enable_rejects_a_flag_load_that_is_missing_or_ambiguous);
    GLUON_RUN_TEST(test_locate_oslist_override_requires_call_from_compat_enable);
    GLUON_RUN_TEST(test_locate_native_build_check_finds_both_checks_and_the_app_lookup);
    GLUON_RUN_TEST(test_locate_native_build_check_needs_one_callee_that_reads_every_platform_string);
    GLUON_RUN_TEST(test_locate_native_build_check_rejects_an_app_lookup_it_cannot_read);
    GLUON_RUN_TEST(test_locate_native_build_check_reads_the_app_lookup_in_other_shapes);
    GLUON_RUN_TEST(test_locate_native_build_check_needs_a_build_check_naming_every_build_string);
    GLUON_RUN_TEST(test_locate_native_build_check_needs_one_function_naming_every_build_string);
    GLUON_RUN_TEST(test_locate_native_build_check_forgets_registers_a_call_or_a_write_takes);
    GLUON_RUN_TEST(test_locate_native_build_check_needs_a_caller_that_gives_the_found_app);
    GLUON_RUN_TEST(test_locate_native_build_check_names_a_missing_string);
    GLUON_RUN_TEST(test_locate_native_build_check_needs_the_macos_question_only_from_the_tracking);
    GLUON_RUN_TEST(test_locate_native_build_check_reads_the_os_type_steam_asks_about);
    GLUON_RUN_TEST(test_locate_native_build_check_needs_steams_guard_before_the_build_check);
    GLUON_RUN_TEST(test_locate_native_build_check_sees_tail_calls_and_taken_addresses);
    GLUON_RUN_TEST(test_locate_native_build_check_reads_the_app_lookup_only_straight);
    GLUON_RUN_TEST(test_locate_native_build_check_joins_the_arms_of_an_if_else);
    GLUON_RUN_TEST(test_locate_native_build_check_keeps_its_limits);
    GLUON_RUN_TEST(test_locate_native_build_check_follows_every_path_of_the_lookup);
    GLUON_RUN_TEST(test_locate_native_build_check_follows_the_path_to_the_build_check);
    GLUON_RUN_TEST(test_locate_native_build_check_rejects_two_slots);
    GLUON_RUN_TEST(test_locate_native_build_check_reads_the_tracking_functions_from_the_function_starts);
    GLUON_RUN_TEST(test_locate_native_build_check_joins_at_the_build_check_call);
    GLUON_RUN_TEST(test_macho_decode_mov_wide);
    GLUON_RUN_TEST(test_macho_insn_leaves_straight_line);
    GLUON_RUN_TEST(test_macho_decode_direct_branch);
    GLUON_RUN_TEST(test_macho_image_find_jumps_in);
    GLUON_RUN_TEST(test_macho_stub_import_name_reads_the_indirect_symbol_table);
    GLUON_RUN_TEST(test_arm64_values_follow_addresses_and_constants_through_straight_code);
    GLUON_RUN_TEST(test_arm64_values_join_keeps_what_both_paths_know);
    GLUON_RUN_TEST(test_arm64_paths_join_what_each_path_carries);
    GLUON_RUN_TEST(test_macho_image_function_bounds_reads_the_function_starts);
    GLUON_RUN_TEST(test_macho_image_from_file_finds_the_function_starts);
    GLUON_RUN_TEST(test_macho_image_from_header_finds_the_function_starts);
    GLUON_RUN_TEST(test_macho_image_find_calls_answers_each_target);
    GLUON_RUN_TEST(test_macho_image_find_xrefs_answers_several_targets_in_one_pass);
    GLUON_RUN_TEST(test_native_build_verdict_follows_steams_rule);
    GLUON_RUN_TEST(test_anchor_db_keeps_string_lists_within_their_bounds);
    GLUON_RUN_TEST(test_native_build_counts_changes_only_a_native_answer_about_the_macos_build);
    GLUON_RUN_TEST(test_macho_insn_written_gprs);
    GLUON_RUN_TEST(test_locate_compat_webui_finds_routes_and_offsets);
    GLUON_RUN_TEST(test_locate_compat_webui_reads_the_message_and_container_layouts);
    GLUON_RUN_TEST(test_locate_compat_webui_rejects_message_layouts_it_cannot_read);
    GLUON_RUN_TEST(test_locate_compat_webui_rejects_containers_it_cannot_read);
    GLUON_RUN_TEST(test_locate_compat_webui_rejects_fields_it_cannot_read);
    GLUON_RUN_TEST(test_locate_compat_webui_finds_the_validator_that_names_both_fields);
    GLUON_RUN_TEST(test_locate_compat_webui_rejects_tool_layouts_it_cannot_read);
    GLUON_RUN_TEST(test_locate_terminate_finds_kill_function);
    GLUON_RUN_TEST(test_locate_all_fills_the_features_of_the_synthetic_steamclient);
    GLUON_RUN_TEST(test_locate_rejects_code_that_differs_from_the_anchor_file);
    GLUON_RUN_TEST(test_locate_ceg_extract_finds_the_stub_the_job_runs);
    GLUON_RUN_TEST(test_locate_ceg_extract_rejects_ambiguous_or_missing_stub_loads);
    GLUON_RUN_TEST(test_locate_ceg_extract_rejects_guid_offsets_that_are_not_three_in_a_row);
    GLUON_RUN_TEST(test_locate_ceg_extract_rejects_flag_stores_that_are_not_one_field);
    GLUON_RUN_TEST(test_locate_ceg_extract_rejects_offsets_outside_the_job_object);
    GLUON_RUN_TEST(test_locate_ceg_extract_rejects_code_that_differs_from_the_anchor_file);
    GLUON_RUN_TEST(test_ceg_guids_parse_needs_drm_and_split);
    GLUON_RUN_TEST(test_ceg_paths);
    GLUON_RUN_TEST(test_locate_ceg_servicecall_finds_the_module_manager);
    GLUON_RUN_TEST(test_locate_ceg_servicecall_rejects_code_that_differs_from_the_anchor_file);
    GLUON_RUN_TEST(test_ceg_servicecall_helpers);
    GLUON_RUN_TEST(test_ceg_run_runs_steamservice_like_a_compat_tool_launch);
    GLUON_RUN_TEST(test_ceg_run_stops_the_whole_run_at_the_timeout);
    GLUON_RUN_TEST(test_ceg_run_refuses_a_game_outside_a_steam_library);
    GLUON_RUN_TEST(test_compat_proto_decodes_requests);
    GLUON_RUN_TEST(test_compat_proto_encodes_tools_response);
    GLUON_RUN_TEST(test_webpatch_targets_every_steamui_script);
    GLUON_RUN_TEST(test_webpatch_replaces_every_gate_in_steam_ui_fixture);
    GLUON_RUN_TEST(test_webpatch_reports_anchors_without_a_gate);
    GLUON_RUN_TEST(test_webpatch_matches_the_shortest_gate_at_the_start);
    GLUON_RUN_TEST(test_webpatch_many_matches_do_not_crowd_out_other_anchors);
    GLUON_RUN_TEST(test_webpatch_patches_a_call_of_an_imported_function);
    GLUON_RUN_TEST(test_webpatch_import_clause_forms);
    GLUON_RUN_TEST(test_webpatch_leaves_other_calls_alone);
    GLUON_RUN_TEST(test_webpatch_nearest_imported_gate_wins_over_other_calls);
    GLUON_RUN_TEST(test_webpatch_patches_both_gate_forms_in_one_script);
    GLUON_RUN_TEST(test_webpatch_seen_counts_anchors_without_a_gate);
    GLUON_RUN_TEST(test_webpatch_ok_once_every_anchor_is_patched);
    GLUON_RUN_TEST(test_webpatch_ok_wins_when_a_script_completes_the_set_with_an_ungated_anchor);
    GLUON_RUN_TEST(test_webpatch_failed_as_soon_as_a_script_holds_an_anchor_without_a_gate);
    GLUON_RUN_TEST(test_webpatch_anchor_patched_earlier_does_not_fail_in_a_later_script);
    GLUON_RUN_TEST(test_webpatch_not_failed_when_an_anchor_has_a_gated_and_an_ungated_occurrence);
    GLUON_RUN_TEST(test_compat_layout_reads_tools_and_mappings);
    GLUON_RUN_TEST(test_compat_layout_survives_bad_pointers);
    GLUON_RUN_TEST(test_compat_layout_reads_short_and_long_tagged_strings);
    GLUON_RUN_TEST(test_env_filter);
    GLUON_RUN_TEST(test_status_line_format);
    GLUON_RUN_TEST(test_macho_uuid_from_header);
    GLUON_RUN_TEST(test_macho_arm64_slice_range);
    GLUON_RUN_TEST(test_macho_uuid_text);
    GLUON_RUN_TEST(test_macho_file_arm64_uuid);
    GLUON_RUN_TEST(test_anchor_db_loads_the_newest_build_as_the_reference);
    GLUON_RUN_TEST(test_anchor_db_passes_over_a_file_of_an_older_schema);
    GLUON_RUN_TEST(test_anchor_db_without_a_usable_file_loads_nothing);
    GLUON_RUN_TEST(test_anchor_db_rejects_a_build_label_that_is_not_a_number);
    GLUON_RUN_TEST(test_steam_build_is_tested_only_on_the_reference_binary);
    GLUON_RUN_TEST(test_anchor_db_ignores_the_removed_webpatch_files_key);
    GLUON_RUN_TEST(test_anchor_db_rejects_old_schema_and_bad_uuid);
    GLUON_RUN_TEST(test_config_resolves_steamclient_path);
    GLUON_RUN_TEST(test_config_disable_list);
    GLUON_RUN_TEST(test_process_classification);
    GLUON_RUN_TEST(test_terminate_policy);
    GLUON_RUN_TEST(test_crash_guard_counts_only_a_crash_dump_of_that_process);
    GLUON_RUN_TEST(test_crash_guard_rejects_truncated_and_hostile_dumps);
    GLUON_RUN_TEST(test_crash_guard_reads_only_regular_files_and_follows_no_links);
    GLUON_RUN_TEST(test_crash_guard_refuses_after_two_crashed_attempts_in_a_row);
    GLUON_RUN_TEST(test_crash_guard_forgets_a_crash_after_an_attempt_without_one);
    GLUON_RUN_TEST(test_crash_guard_counts_no_start_that_hooked_nothing);
    GLUON_RUN_TEST(test_crash_guard_judges_an_attempt_that_ended_before_the_next_one_hooked);
    GLUON_RUN_TEST(test_crash_guard_starts_over_for_another_build_reference_or_enabler);
    GLUON_RUN_TEST(test_crash_guard_survives_a_bad_record);
    GLUON_RUN_TEST(test_crash_guard_leaves_the_record_of_a_running_process);
    GLUON_RUN_TEST(test_read_fd_bounded);
    GLUON_RUN_TEST(test_terminate_action_scan_window);
    printf("enabler unit tests: %d passed\n", g_gluon_tests_run);
    return 0;
}
