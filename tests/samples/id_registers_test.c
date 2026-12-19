/*
 * CPU ID register sample. On the arm64 runtime wineboot publishes the host's ID registers as "CP 40xx" values under
 * HKLM\HARDWARE\DESCRIPTION\System\CentralProcessor\0, which FEX reads to decide what the host supports. Checks that
 * ID_AA64ISAR0_EL1.Atomic (CP 4030, bits 23:20) reports LSE atomics and ID_AA64MMFR2_EL1.AT (CP 403A, bits 35:32)
 * reports LSE2 when the host has them. Usage: id_registers_test <host has FEAT_LSE: 0|1> <host has FEAT_LSE2: 0|1>,
 * from sysctl hw.optional.arm.FEAT_LSE and FEAT_LSE2. Prints "id_registers: OK" and exits 0 on success; otherwise the
 * last line says what is wrong, and the exit code is 1.
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

#define CPU_KEY "HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0"

static int read_register(const char *name, ULONGLONG *value) {
    DWORD size = sizeof(*value), type = 0;
    LONG status = RegGetValueA(HKEY_LOCAL_MACHINE, CPU_KEY, name, RRF_RT_REG_QWORD, &type, value, &size);
    if (status == ERROR_SUCCESS) return 1;
    printf("id_registers: FAIL %s is missing under HKLM\\%s (error %ld)\n", name, CPU_KEY, status);
    return 0;
}

static int check_field(const char *name, const char *field, int shift, unsigned minimum) {
    ULONGLONG value;
    unsigned level;
    if (!read_register(name, &value)) return 0;
    level = (unsigned)((value >> shift) & 0xf);
    if (level >= minimum) return 1;
    printf("id_registers: FAIL %s = 0x%llx, %s is %u, expected at least %u\n", name, value, field, level, minimum);
    return 0;
}

int main(int argc, char **argv) {
    int lse, lse2;
    if (argc != 3) {
        printf("id_registers: FAIL usage: id_registers_test <FEAT_LSE 0|1> <FEAT_LSE2 0|1>\n");
        return 2;
    }
    lse = atoi(argv[1]);
    lse2 = atoi(argv[2]);
    if (lse && !check_field("CP 4030", "ISAR0.Atomic", 20, 2)) return 1;
    if (lse2 && !check_field("CP 403A", "MMFR2.AT", 32, 1)) return 1;
    printf("id_registers: OK (LSE %d, LSE2 %d)\n", lse, lse2);
    return 0;
}
