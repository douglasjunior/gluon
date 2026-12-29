# 0061 — Report the ARM64 ID registers on macOS so FEX uses the host's atomics

- Status: Accepted
- Date: 2026-12-18

## Context and Problem Statement

On the `arm64` variant FEX learns what the host CPU supports from the ID registers that Wine publishes as
`CP 40xx` values under `HKLM\HARDWARE\DESCRIPTION\System\CentralProcessor\N` (`Source/Windows/Common/CPUFeatures.cpp`
in FEX). Wine fills them from the SMBIOS block that `get_core_id_regs_arm64` in `dlls/ntdll/unix/system.c` builds, and
only Linux reads them; on macOS the function is a stub, so no `CP 40xx` value exists. FEX then assumes an ARMv8.0 host
without LSE, and emulates every x86 locked instruction (`lock cmpxchg`, `xchg`) with a load/store exclusive loop. Those
loops collapse under contention on Apple cores.

Measured with 32-bit test programs on the `arm64` runtime: a Wine-style spin lock with 4 threads reached 76k-296k
acquisitions/s, with a worst acquire of 130 ms, against 2.8M/s on `cx`; an SRW lock with 8 threads reached 202
acquisitions/s; a condition variable with 16 waiters woke 12 times per second. Writing only `CP 4030` = `0x200000`
(ID_AA64ISAR0_EL1.Atomic = 2) into the registry raised them to 5.6M/s, 1.8M/s and 31,949 wakes/s of 32,000. BioShock on
`arm64` freezes with many threads spinning; these registers were the first suspect, and reporting them did not end that
freeze ([bioshock.md](../../.agents/skills/game-compatibility/references/bioshock.md#freeze-and-deadlock-on-arm64)).

macOS does not let a process read the ID registers (reads trap), but the kernel reports each feature through
`sysctl hw.optional.arm.<name>`, which Wine's `has_feature` already uses for the processor feature flags.

## Considered Options

- Leave the registers out and make each contended lock cheaper: the cost is in every locked instruction FEX emulates,
  in Wine, in DXMT and in games.
- Write only the atomics field (`ISAR0.Atomic`).
- Build the registers from the `hw.optional.arm` features, every field macOS has a feature for.
- Make FEX detect features on macOS itself, without the registry.

## Decision Outcome

Chosen option: "Build the registers from the `hw.optional.arm` features".
`patches/wine-arm64/ntdll-unix-macos-id-registers.patch` adds a macOS branch to `get_core_id_regs_arm64` with a table of
register, field shift, value and feature name. It reports MIDR_EL1 (the value Wine already computes for the CPU),
ID_AA64PFR0/1, ISAR0-2 and MMFR0-2. Where a feature supersedes another (PMULL over AES, SHA512 over SHA256, FlagM2,
DPB2, LRCPC2, EBF16) the larger field value wins. FEX then enables LSE, LSE2, RCPC, FlagM, the crypto instructions and
the other extensions it has faster code for, and not only the atomics that caused the freeze; the table is the same size
and as easy to check as a single field would be.

SVE, SME and MTE fields are not reported: FEX disables SVE, and MTE is not usable by a Wine process. CTR_EL0 is not
reported either: macOS does not let a process read it, and FEX skips a zero CTR. A FEX that changes how it reads the
registry needs this decision looked at again.

The approach, mapping the features the kernel reports to ID register fields, comes from the commit "ntdll: Report the
ARM64 ID registers on macOS" in [jdrly/wine](https://github.com/jdrly/wine) (`3e34ade`, LGPL-2.1-or-later). The table
and the code are Gluon's own.

Two samples check the result in `smoke.sh`: `id_registers_test.c` reads `CP 4030` and `CP 403A` and compares them with
the host's `FEAT_LSE` and `FEAT_LSE2`, and `condvar_wake_test.c` wakes 16 waiters of one condition variable 2000 times per
second in a 32-bit process and fails below a floor far above the broken rate and well below the fixed one (a contended
spin lock was too noisy for a floor: 370k to 3.2M acquisitions/s with the patch).

### Consequences

- Good: contended locks, SRW locks and condition variables in x86 code run at the speed of the host's atomics.
- Good: FEX stops hiding the host's instruction sets from x86 code (SSE4.2, PCLMULQDQ, AES and SHA depend on the same
  registers).
- Bad: MIDR_EL1 carries no part number (Wine reports implementer `0x61` only), so any quirk FEX keys on the CPU model
  does not apply.
- Bad: the values are the same for every core, because macOS reports features for the whole machine, where a Linux
  host would read each core's own.
- Bad: the table follows the sysctl names macOS exposes; a feature macOS adds stays unreported until a row is added.

## More Information

[0056](0056-native-arm64-variant-with-fex.md), [patches/wine-arm64](../../patches/wine-arm64),
`tests/samples/id_registers_test.c`, `tests/samples/condvar_wake_test.c`.
