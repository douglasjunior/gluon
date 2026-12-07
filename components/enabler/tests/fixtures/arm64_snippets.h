#ifndef GLUON_TEST_ARM64_SNIPPETS_H
#define GLUON_TEST_ARM64_SNIPPETS_H

#include <stdint.h>

/* Synthetic ARM64 function snippet at text_vmaddr = 0x10000, referencing cstring at 0x20010:
 *   0x10000: d10103ff  sub sp, sp, #0x40
 *   0x10004: a9014ff4  stp x20, x19, [sp, #0x10]
 *   0x10008: 90000080  adrp x0, 0x20000
 *   0x1000c: 91004000  add x0, x0, #0x10
 *   0x10010: 39604268  ldrb w8, [x19, #0x810]
 *   0x10014: 94000003  bl 0x10020
 *   0x10018: 5280fa08  mov w8, #0x7d0 (2000)
 *   0x1001c: 14000002  b 0x10024
 *   0x10020: d65f03c0  ret
 *   0x10024: d65f03c0  ret
 */
static const uint32_t k_arm64_test_insns[] = {
    0xd10103ffu,
    0xa9014ff4u,
    0x90000080u,
    0x91004000u,
    0x39604268u,
    0x94000003u,
    0x5280fa08u,
    0x14000002u,
    0xd65f03c0u,
    0xd65f03c0u,
};

#endif
