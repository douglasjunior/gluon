#include "locator/arm64_values.h"

bool arm64_holds_address(const Arm64Values *values, uint8_t reg) {
    return (values->addresses & macho_gpr_bit(reg)) != 0;
}

bool arm64_holds_constant(const Arm64Values *values, uint8_t reg) {
    return (values->constants & macho_gpr_bit(reg)) != 0;
}

void arm64_values_step(Arm64Values *values, uint32_t insn, uint64_t pc) {
    uint8_t rd = 0, rn = 0;
    uint32_t imm = 0;
    uint64_t value = 0;
    uint32_t *kind = NULL;
    if (macho_decode_adrp(insn, pc, &rd, &value)) {
        kind = &values->addresses;
    } else if (macho_decode_add_imm(insn, &rd, &rn, &imm) && arm64_holds_address(values, rn)) {
        value = values->value[rn] + imm;
        kind = &values->addresses;
    } else if (macho_decode_mov_wide(insn, &rd, &value)) {
        kind = &values->constants;
    }
    uint32_t forgotten = macho_insn_forgotten_gprs(insn);
    values->addresses &= ~forgotten;
    values->constants &= ~forgotten;
    if (kind && macho_gpr_bit(rd)) {
        values->value[rd] = value;
        values->set_at[rd] = pc;
        *kind |= macho_gpr_bit(rd);
    }
}

void arm64_values_join(Arm64Values *into, const Arm64Values *other) {
    uint32_t same = 0;
    for (unsigned r = 0; r < ARM64_REG_SP; r++) {
        if (into->value[r] == other->value[r]) same |= macho_gpr_bit((uint8_t)r);
    }
    into->addresses &= other->addresses & same;
    into->constants &= other->constants & same;
}

Arm64Values arm64_values_at(const MachoImage *img, uint64_t pc, uint32_t scan_back) {
    Arm64Values values = {0};
    uint64_t from = pc > img->text_vmaddr + scan_back ? pc - scan_back : img->text_vmaddr;
    for (; from < pc; from += ARM64_INSN_BYTES) arm64_values_step(&values, macho_read_u32_vm(img, from), from);
    return values;
}

bool arm64_constant_before(const MachoImage *img, uint64_t pc, uint32_t scan_back, uint8_t reg, uint64_t *out,
                           uint64_t *set_at) {
    Arm64Values values = arm64_values_at(img, pc, scan_back);
    if (!arm64_holds_constant(&values, reg)) return false;
    *out = values.value[reg];
    if (set_at) *set_at = values.set_at[reg];
    return true;
}
