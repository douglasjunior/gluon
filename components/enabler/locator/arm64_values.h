#ifndef GLUON_ARM64_VALUES_H
#define GLUON_ARM64_VALUES_H

#include "locator/macho_scan.h"

#include <stdbool.h>
#include <stdint.h>

/* What a forward scan of straight code knows about each general-purpose register: an address (adrp, then add) or a
 * constant (MOVZ, MOVN), and the pc that set it. Any other write, a call (x0..x18 and x30) included, forgets it, and
 * what leaves the straight line (b, br, ret, brk, udf) forgets them all. */
typedef struct {
    uint32_t addresses;
    uint32_t constants;
    uint64_t value[ARM64_REG_SP];
    uint64_t set_at[ARM64_REG_SP];
} Arm64Values;

bool arm64_holds_address(const Arm64Values *values, uint8_t reg);
bool arm64_holds_constant(const Arm64Values *values, uint8_t reg);

/* The registers after the instruction at pc. */
void arm64_values_step(Arm64Values *values, uint32_t insn, uint64_t pc);

/* What both into and other know, as where two paths meet; set_at keeps into's. */
void arm64_values_join(Arm64Values *into, const Arm64Values *other);

/* What the code in the scan_back bytes before pc leaves in the registers when it reaches pc. */
Arm64Values arm64_values_at(const MachoImage *img, uint64_t pc, uint32_t scan_back);

/* The constant that code leaves in reg at pc; set_at (may be NULL) is where it was set. */
bool arm64_constant_before(const MachoImage *img, uint64_t pc, uint32_t scan_back, uint8_t reg, uint64_t *out,
                           uint64_t *set_at);

#endif
