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

/* CEG GUID extraction in steamclient.dylib of Steam build 1794536281, reduced to the words the ceg_extract locator
 * reads. The adrp/add pairs marked "re-encoded" point at the build's own addresses; tests rewrite them to the
 * synthetic image's strings and functions. */

/* CClientDRMDownloadJob's GUID-extraction step, a stub on macOS (0x64a9b0): it only logs the failure line. */
static const uint32_t k_ceg_stub_insns[] = {
    0xa9bd6ffcu, /* stp x28, x27, [sp, #-0x30]! */
    0xa9014ff4u, /* stp x20, x19, [sp, #0x10] */
    0xa9027bfdu, /* stp x29, x30, [sp, #0x20] */
    0x910083fdu, /* add x29, sp, #0x20 */
    0xd110c3ffu, /* sub sp, sp, #0x430 */
    0xaa0003f3u, /* mov x19, x0 */
    0x39466008u, /* ldrb w8, [x0, #0x198] */
    0x373802c8u, /* tbnz w8, #7, (the other log line) */
    0xf940f668u, /* ldr x8, [x19, #0x1e8]: the executable's path */
    0xf100011fu, /* cmp x8, #0 */
    0xb9417e73u, /* ldr w19, [x19, #0x17c]: the app id */
    0xa900a3f3u, /* stp x19, x8, [sp, #0x8] */
    0xf90003f4u, /* str x20, [sp] */
    0xb0007c21u, /* adrp x1, (the failure line), re-encoded */
    0x913cc421u, /* add x1, x1, (the failure line), re-encoded */
    0xd65f03c0u, /* ret (the real stub logs and returns) */
};
enum { CEG_STUB_STRING_ADRP = 13 };

/* The job (from 0x649f08): it takes the stub's address for the threaded step named by the job string, then
 * converts the three GUIDs at x19 + 0x1b8, 0x1c8 and 0x1d8 to text. */
static const uint32_t k_ceg_job_insns[] = {
    0xb0000008u, /* adrp x8, (the stub), re-encoded */
    0x9126c108u, /* add x8, x8, (the stub), re-encoded */
    0xa90522f3u, /* stp x19, x8, [x23, #0x50] */
    0xf90032ffu, /* str xzr, [x23, #0x60] */
    0xd0007c20u, /* adrp x0, (the job string), re-encoded */
    0x913a2c00u, /* add x0, x0, (the job string), re-encoded */
    0x910383e1u, /* add x1, sp, #0xe0 */
    0xd2800002u, /* mov x2, #0 */
    0xd2800003u, /* mov x3, #0 */
    0x9106e276u, /* add x22, x19, #0x1b8: drm GUID */
    0xaa1603e0u, /* mov x0, x22 */
    0x91072275u, /* add x21, x19, #0x1c8: split GUID */
    0xaa1503e0u, /* mov x0, x21 */
    0x91076274u, /* add x20, x19, #0x1d8: merge GUID */
    0xd65f03c0u, /* ret */
};
enum { CEG_JOB_STUB_ADRP = 0, CEG_JOB_STRING_ADRP = 4 };

/* The job's constructor (from 0x6496d0): after naming the job it stores the download flags, 0x8c when
 * Plat_IsSteamOS() (a compatibility-tool launch) and 0xa otherwise. */
static const uint32_t k_ceg_ctor_insns[] = {
    0xd0007c22u, /* adrp x2, (the constructor string), re-encoded */
    0x91358c42u, /* add x2, x2, (the constructor string), re-encoded */
    0xd503201fu, /* nop (bl and the field stores in between) */
    0x340004c0u, /* cbz w0, (the native branch) */
    0x52801188u, /* mov w8, #0x8c */
    0xb9019a68u, /* str w8, [x19, #0x198] */
    0xd503201fu, /* nop (the compatibility-tool command in between) */
    0x52800148u, /* mov w8, #0xa */
    0xb9019a68u, /* str w8, [x19, #0x198] */
    0xd65f03c0u, /* ret */
};
enum { CEG_CTOR_STRING_ADRP = 0 };

/* steamservice.dylib of the same build: CClientModuleManagerBase::AddModule (0x13bc0) up to its "invalid module"
 * assert. */
static const uint32_t k_svc_add_insns[] = {
    0xd10143ffu, /* sub sp, sp, #0x50 */
    0xa9015ff8u, /* stp x24, x23, [sp, #0x10] */
    0xa90257f6u, /* stp x22, x21, [sp, #0x20] */
    0xa9034ff4u, /* stp x20, x19, [sp, #0x30] */
    0xa9047bfdu, /* stp x29, x30, [sp, #0x40] */
    0x910103fdu, /* add x29, sp, #0x40 */
    0x90001ee2u, /* adrp x2, (the assert), re-encoded */
    0x91038842u, /* add x2, x2, (the assert), re-encoded */
    0xd65f03c0u, /* ret */
};
enum { SVC_ADD_STRING_ADRP = 6 };

/* CallFunction (0x13768): it reads its stack arguments (output size pointer, output pointer, input size), allocates
 * the output through Steam's allocator (slot 0x10), checks the result against 1 and returns 15 for a too small
 * buffer, then asserts on the result. */
static const uint32_t k_svc_call_insns[] = {
    0xd101c3ffu, /* sub sp, sp, #0x70 */
    0xa9016ffcu, /* stp x28, x27, [sp, #0x10] */
    0xa9067bfdu, /* stp x29, x30, [sp, #0x60] */
    0x910183fdu, /* add x29, sp, #0x60 */
    0xf94013bbu, /* ldr x27, [x29, #0x20]: output size pointer */
    0xb940037au, /* ldr w26, [x27] */
    0xf9400fbcu, /* ldr x28, [x29, #0x18]: output pointer */
    0xb94013b9u, /* ldr w25, [x29, #0x10]: input size */
    0x94000000u, /* bl (the allocator), re-encoded */
    0xf9400008u, /* ldr x8, [x0] */
    0xf9400908u, /* ldr x8, [x8, #0x10] */
    0xaa1a03e1u, /* mov x1, x26 */
    0xd63f0100u, /* blr x8 */
    0x7100041fu, /* cmp w0, #0x1 */
    0x528001e8u, /* mov w8, #0xf */
    0x90001ee2u, /* adrp x2, (the assert), re-encoded */
    0x91027c42u, /* add x2, x2, (the assert), re-encoded */
    0xd65f03c0u, /* ret */
};
enum { SVC_CALL_ALLOCATOR_BL = 8, SVC_CALL_STRING_ADRP = 15 };

/* The getter that returns "CWorkItemFunctionCall::ThreadProcess" (0x12e18) and ThreadProcess right after it: it reads
 * the work item's flags at 0x11c, sends calls with bit 3 to the compatibility-tool stub and the others to
 * CallFunction. */
static const uint32_t k_svc_work_insns[] = {
    0x90001ee0u, /* adrp x0, (the name), re-encoded */
    0x913e7400u, /* add x0, x0, (the name), re-encoded */
    0xd65f03c0u, /* ret */
    0xd10103ffu, /* sub sp, sp, #0x40 (ThreadProcess) */
    0xa9024ff4u, /* stp x20, x19, [sp, #0x20] */
    0xa9037bfdu, /* stp x29, x30, [sp, #0x30] */
    0x9100c3fdu, /* add x29, sp, #0x30 */
    0xaa0003f3u, /* mov x19, x0 */
    0xb9411c02u, /* ldr w2, [x0, #0x11c]: the flags */
    0x371800a2u, /* tbnz w2, #3, (the compatibility-tool stub call) */
    0x94000000u, /* bl CallFunction, re-encoded */
    0xd65f03c0u, /* ret */
};
enum { SVC_WORK_STRING_ADRP = 0, SVC_WORK_CALL_BL = 10 };

#endif
