/*
 * Hardware debug register sample. Exercises CONTEXT_DEBUG_REGISTERS (Dr0-Dr3, Dr6, Dr7) through
 * GetThreadContext/SetThreadContext and a hardware execute breakpoint trapping with EXCEPTION_SINGLE_STEP and resuming
 * via EFLAGS.RF without clearing Dr0/Dr7, then arms Dr0 with a CONTEXT_CONTROL set on the current thread, which resumes
 * at the new instruction pointer instead of returning. Requires x86 hardware debug register emulation (arm64+FEX runtime; skipped
 * under Rosetta 2). Prints "debug_registers: OK" and exits 0 on success.
 */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>

#define EFLAGS_RF 0x10000U

static __attribute__((noinline)) int bp_target(int x) {
    __asm__ volatile("" : "+r"(x));
    return x + 41;
}

static int (*volatile call_target)(int) = bp_target;

static volatile LONG hits = 0;
static volatile LONG veh_bad_rip = 0;
static volatile LONG veh_bad_dr6 = 0;
static volatile LONG resumed = 0;
static CONTEXT self_ctx;

static LONG CALLBACK veh(EXCEPTION_POINTERS *ep) {
    if (ep->ExceptionRecord->ExceptionCode != EXCEPTION_SINGLE_STEP) return EXCEPTION_CONTINUE_SEARCH;
    LONG n = InterlockedIncrement(&hits);
    if (ep->ContextRecord->Rip != (DWORD64)(uintptr_t)&bp_target) InterlockedExchange(&veh_bad_rip, 1);
    if ((ep->ContextRecord->Dr6 & 1ULL) == 0) InterlockedExchange(&veh_bad_dr6, 1);
    ep->ContextRecord->EFlags |= EFLAGS_RF;
    if (n > 4) ep->ContextRecord->Dr7 = 0;
    return EXCEPTION_CONTINUE_EXECUTION;
}

static int fail(const char *msg, PVOID handler) {
    if (handler) RemoveVectoredExceptionHandler(handler);
    printf("debug_registers: FAIL %s\n", msg);
    return 1;
}

int main(void) {
    CONTEXT ctx = {0}, got = {0};
    ctx.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    ctx.Dr0 = 0x1111222233334444ULL;
    ctx.Dr1 = 0x5555666677778888ULL;
    ctx.Dr2 = 0x9999aaaabbbbccccULL;
    ctx.Dr3 = 0xddddeeeeffff0000ULL;
    ctx.Dr7 = 0x00000400ULL;
    if (!SetThreadContext(GetCurrentThread(), &ctx)) return fail("SetThreadContext round-trip failed", NULL);

    got.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    if (!GetThreadContext(GetCurrentThread(), &got)) return fail("GetThreadContext round-trip failed", NULL);
    if (got.Dr0 != ctx.Dr0 || got.Dr1 != ctx.Dr1 || got.Dr2 != ctx.Dr2 || got.Dr3 != ctx.Dr3 ||
        (got.Dr7 & 0xFFULL) != 0) {
        return fail("debug register round-trip mismatch", NULL);
    }

    PVOID handler = AddVectoredExceptionHandler(1, veh);
    if (!handler) return fail("AddVectoredExceptionHandler failed", NULL);

    CONTEXT bp = {0};
    bp.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    bp.Dr0 = (DWORD64)(uintptr_t)&bp_target;
    bp.Dr7 = 0x1ULL;
    if (!SetThreadContext(GetCurrentThread(), &bp)) return fail("SetThreadContext enable L0 failed", handler);

    int r1 = call_target(1);
    if (r1 != 42 || hits != 1 || veh_bad_rip || veh_bad_dr6) {
        return fail("first hardware breakpoint call did not trap cleanly with EFLAGS.RF resume", handler);
    }

    int r2 = call_target(2);
    if (r2 != 43 || hits != 2 || veh_bad_rip || veh_bad_dr6) {
        return fail("second hardware breakpoint call failed (EFLAGS.RF did not auto-clear)", handler);
    }

    CONTEXT clear = {0};
    clear.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    if (!SetThreadContext(GetCurrentThread(), &clear)) return fail("SetThreadContext clear L0 failed", handler);

    int r3 = call_target(3);
    if (r3 != 44 || hits != 2) return fail("breakpoint still fired after clearing Dr7", handler);

    /* Execution comes back here a second time, from the SetThreadContext below. */
    RtlCaptureContext(&self_ctx);
    if (!resumed) {
        resumed = 1;
        self_ctx.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER | CONTEXT_DEBUG_REGISTERS;
        self_ctx.Dr0 = (DWORD64)(uintptr_t)&bp_target;
        self_ctx.Dr7 = 0x1ULL;
        SetThreadContext(GetCurrentThread(), &self_ctx);
        return fail("SetThreadContext with CONTEXT_CONTROL on the current thread returned", handler);
    }

    int r4 = call_target(4);
    if (r4 != 45 || hits != 3) return fail("breakpoint armed together with CONTEXT_CONTROL did not fire", handler);

    if (!SetThreadContext(GetCurrentThread(), &clear)) return fail("SetThreadContext clear L0 failed", handler);

    RemoveVectoredExceptionHandler(handler);
    printf("debug_registers: OK\n");
    return 0;
}
