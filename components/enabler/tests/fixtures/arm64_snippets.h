#ifndef GLUON_TEST_ARM64_SNIPPETS_H
#define GLUON_TEST_ARM64_SNIPPETS_H

#include <stdint.h>

/* Synthetic ARM64 function snippet at text_vmaddr = 0x10000, referencing the cstring at 0x20010. */
static const uint32_t k_arm64_test_insns[] = {
    0xd10103ffu, /* 0x10000: sub sp, sp, #0x40 */
    0xa9014ff4u, /* 0x10004: stp x20, x19, [sp, #0x10] */
    0x90000080u, /* 0x10008: adrp x0, 0x20000 */
    0x91004000u, /* 0x1000c: add x0, x0, #0x10 */
    0x39604268u, /* 0x10010: ldrb w8, [x19, #0x810] */
    0x94000003u, /* 0x10014: bl 0x10020 */
    0x5280fa08u, /* 0x10018: mov w8, #0x7d0 (2000) */
    0x14000002u, /* 0x1001c: b 0x10024 */
    0xd65f03c0u, /* 0x10020: ret */
    0xd65f03c0u, /* 0x10024: ret */
};

#endif
