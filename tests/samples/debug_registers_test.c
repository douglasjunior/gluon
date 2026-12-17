/*
 * Hardware debug register sample. Exercises CONTEXT_DEBUG_REGISTERS (Dr0-Dr3, Dr6, Dr7) through
 * GetThreadContext/SetThreadContext: the registers round-trip; a hardware execute breakpoint traps with
 * EXCEPTION_SINGLE_STEP and Dr6.B0, and resumes via EFLAGS.RF without clearing Dr0/Dr7; a breakpoint is per thread, so
 * another thread runs the same code without trapping and the owner's breakpoint still fires afterwards; the debug
 * registers of another, suspended thread can be read and set; and Dr0 armed with a CONTEXT_CONTROL set on the current
 * thread, which resumes at the new instruction pointer instead of returning, fires. Requires x86 hardware debug register
 * emulation (arm64+FEX runtime; skipped under Rosetta 2). Prints "debug_registers: OK" and exits 0 on success.
 */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>

#define EFLAGS_RF 0x10000U
/* Dr7: L0, the local enable of breakpoint 0 as an execute breakpoint (R/W 00, LEN 00). */
#define DR7_L0_EXECUTE 0x1ULL
/* Dr6 condition bits: B0-B3, BD, BS and BT. A breakpoint 0 hit sets B0 and only B0. */
#define DR6_CONDITIONS 0xE00FULL
#define DR6_B0 0x1ULL

static __attribute__((noinline)) int bp_target(int x) {
    __asm__ volatile("" : "+r"(x));
    return x + 41;
}

static int (*volatile call_target)(int) = bp_target;

static volatile LONG hits_main = 0;
static volatile LONG hits_worker = 0;
static volatile LONG veh_bad_rip = 0;
static volatile LONG veh_bad_dr6 = 0;
static volatile LONG resumed = 0;
static DWORD main_tid;
static CONTEXT self_ctx;

static LONG CALLBACK veh(EXCEPTION_POINTERS *ep) {
    if (ep->ExceptionRecord->ExceptionCode != EXCEPTION_SINGLE_STEP) return EXCEPTION_CONTINUE_SEARCH;
    InterlockedIncrement(GetCurrentThreadId() == main_tid ? &hits_main : &hits_worker);
    if (ep->ContextRecord->Rip != (DWORD64)(uintptr_t)&bp_target) InterlockedExchange(&veh_bad_rip, 1);
    if ((ep->ContextRecord->Dr6 & DR6_CONDITIONS) != DR6_B0) InterlockedExchange(&veh_bad_dr6, 1);
    ep->ContextRecord->EFlags |= EFLAGS_RF;
    return EXCEPTION_CONTINUE_EXECUTION;
}

static int fail(const char *msg, PVOID handler) {
    if (handler) RemoveVectoredExceptionHandler(handler);
    printf("debug_registers: FAIL %s (main hits %ld, worker hits %ld)\n", msg, hits_main, hits_worker);
    return 1;
}

static BOOL set_dr0(HANDLE thread, DWORD64 dr0, DWORD64 dr7) {
    CONTEXT ctx = {0};
    ctx.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    ctx.Dr0 = dr0;
    ctx.Dr7 = dr7;
    return SetThreadContext(thread, &ctx);
}

/* A worker calls the breakpoint target once each time it is started, and reports the result. */
struct worker {
    HANDLE thread, go, done;
    volatile LONG stop;
    int result;
};

static DWORD WINAPI worker_main(void *arg) {
    struct worker *w = arg;
    for (;;) {
        WaitForSingleObject(w->go, INFINITE);
        if (w->stop) return 0;
        w->result = call_target(7);
        SetEvent(w->done);
    }
}

static BOOL worker_call(struct worker *w) {
    SetEvent(w->go);
    return WaitForSingleObject(w->done, 10000) == WAIT_OBJECT_0 && w->result == 48;
}

static int check_round_trip(void) {
    /* Data breakpoints (R/W 01, LEN 11) at addresses nothing writes, so no exception follows: every bit of Dr7 the
     * sample sets, enable bits included, must come back. */
    CONTEXT ctx = {0}, got = {0};
    ctx.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    ctx.Dr0 = 0x10000000ULL;
    ctx.Dr1 = 0x10000010ULL;
    ctx.Dr2 = 0x10000020ULL;
    ctx.Dr3 = 0x10000030ULL;
    ctx.Dr6 = 0xFFFF0FF0ULL;
    ctx.Dr7 = 0xDDDD0155ULL;
    if (!SetThreadContext(GetCurrentThread(), &ctx)) return fail("SetThreadContext round-trip failed", NULL);

    got.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    if (!GetThreadContext(GetCurrentThread(), &got)) return fail("GetThreadContext round-trip failed", NULL);
    if ((got.ContextFlags & CONTEXT_DEBUG_REGISTERS) != CONTEXT_DEBUG_REGISTERS) return fail("context lost CONTEXT_DEBUG_REGISTERS", NULL);
    if (got.Dr0 != ctx.Dr0 || got.Dr1 != ctx.Dr1 || got.Dr2 != ctx.Dr2 || got.Dr3 != ctx.Dr3 || got.Dr7 != ctx.Dr7)
        return fail("debug register round-trip mismatch", NULL);
    if (got.Dr6 != ctx.Dr6) return fail("Dr6 round-trip mismatch", NULL);
    if (!set_dr0(GetCurrentThread(), 0, 0)) return fail("SetThreadContext clear failed", NULL);
    return 0;
}

int main(void) {
    struct worker w = {0};
    main_tid = GetCurrentThreadId();

    if (check_round_trip()) return 1;

    PVOID handler = AddVectoredExceptionHandler(1, veh);
    if (!handler) return fail("AddVectoredExceptionHandler failed", NULL);

    if (!set_dr0(GetCurrentThread(), (DWORD64)(uintptr_t)&bp_target, DR7_L0_EXECUTE))
        return fail("SetThreadContext enable L0 failed", handler);

    int r1 = call_target(1);
    if (r1 != 42 || hits_main != 1 || veh_bad_rip || veh_bad_dr6)
        return fail("first hardware breakpoint call did not trap with Dr6.B0 and resume with EFLAGS.RF", handler);

    int r2 = call_target(2);
    if (r2 != 43 || hits_main != 2 || veh_bad_rip || veh_bad_dr6)
        return fail("second hardware breakpoint call failed (EFLAGS.RF did not auto-clear)", handler);

    /* The main thread's breakpoint is still armed: a worker running the same code must not trap, and the main
     * thread's breakpoint must still fire after the worker ran it. */
    w.go = CreateEventW(NULL, FALSE, FALSE, NULL);
    w.done = CreateEventW(NULL, FALSE, FALSE, NULL);
    w.thread = CreateThread(NULL, 0, worker_main, &w, 0, NULL);
    if (!w.go || !w.done || !w.thread) return fail("worker creation failed", handler);
    if (!worker_call(&w) || hits_worker != 0) return fail("main thread's breakpoint fired on another thread", handler);
    if (call_target(3) != 44 || hits_main != 3 || veh_bad_rip || veh_bad_dr6)
        return fail("main thread's breakpoint did not fire after another thread ran the code", handler);

    /* The worker waits for its next start: suspend it, set and read back its debug registers, then let it run. */
    if (SuspendThread(w.thread) == (DWORD)-1) return fail("SuspendThread failed", handler);
    if (!set_dr0(w.thread, (DWORD64)(uintptr_t)&bp_target, DR7_L0_EXECUTE))
        return fail("SetThreadContext on a suspended thread failed", handler);
    CONTEXT other = {0};
    other.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    if (!GetThreadContext(w.thread, &other)) return fail("GetThreadContext on a suspended thread failed", handler);
    if (other.Dr0 != (DWORD64)(uintptr_t)&bp_target || other.Dr7 != DR7_L0_EXECUTE)
        return fail("debug registers of a suspended thread did not round-trip", handler);
    if (ResumeThread(w.thread) == (DWORD)-1) return fail("ResumeThread failed", handler);
    if (!worker_call(&w) || hits_worker != 1 || veh_bad_rip || veh_bad_dr6)
        return fail("breakpoint set on a suspended thread did not fire on it", handler);

    w.stop = 1;
    SetEvent(w.go);
    WaitForSingleObject(w.thread, 10000);

    if (!set_dr0(GetCurrentThread(), 0, 0)) return fail("SetThreadContext clear L0 failed", handler);
    int r4 = call_target(4);
    if (r4 != 45 || hits_main != 3) return fail("breakpoint still fired after clearing Dr7", handler);

    /* Execution comes back here a second time, from the SetThreadContext below. */
    RtlCaptureContext(&self_ctx);
    if (!resumed) {
        resumed = 1;
        self_ctx.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER | CONTEXT_DEBUG_REGISTERS;
        self_ctx.Dr0 = (DWORD64)(uintptr_t)&bp_target;
        self_ctx.Dr7 = DR7_L0_EXECUTE;
        SetThreadContext(GetCurrentThread(), &self_ctx);
        return fail("SetThreadContext with CONTEXT_CONTROL on the current thread returned", handler);
    }

    int r5 = call_target(5);
    if (r5 != 46 || hits_main != 4) return fail("breakpoint armed together with CONTEXT_CONTROL did not fire", handler);

    if (!set_dr0(GetCurrentThread(), 0, 0)) return fail("SetThreadContext clear L0 failed", handler);

    RemoveVectoredExceptionHandler(handler);
    printf("debug_registers: OK\n");
    return 0;
}
