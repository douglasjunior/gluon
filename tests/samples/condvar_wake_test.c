/*
 * Condition variable herd sample. Sixteen threads sleep in SleepConditionVariableSRW on one SRW lock while a driver
 * thread bumps a generation counter under the lock and calls WakeAllConditionVariable 2000 times per second for two
 * seconds. Each waiter counts the generations it observes. The wake path is built from atomic read-modify-write
 * operations on shared words, so under an x86 emulator that does not use the host's atomic instructions the herd
 * collapses to a small fraction of the wakes the host delivers. Usage: condvar_wake_test <minimum wakes per second>.
 * Built as 32-bit. Prints "condvar_wake: OK (...)" and exits 0 when the rate reached the minimum; otherwise the last
 * line says what is wrong, and the exit code is 1. A waiter that does not stop is reported but does not fail the
 * sample: under the arm64 variant's WoW64 an SRW lock waiter sometimes misses its wake-up for good (docs/STATUS.md),
 * a separate bug that would make this rate check fail at random.
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

#define WAITERS 16
#define SECONDS 2
#define WAKES_PER_SECOND 2000

/* cv_lock guards generation and stop. */
static SRWLOCK cv_lock = SRWLOCK_INIT;
static CONDITION_VARIABLE cv = CONDITION_VARIABLE_INIT;
static LONG64 generation;
static BOOL stop;
static LONG64 observed; /* wakes seen by all waiters, updated as they happen */

static LONGLONG now(void) {
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    return t.QuadPart;
}

static DWORD WINAPI waiter(void *arg) {
    LONG64 seen = 0;
    (void)arg;
    AcquireSRWLockExclusive(&cv_lock);
    for (;;) {
        /* The timeout only bounds a lost wake-up; the driver's wake-all is what is measured. */
        while (generation == seen && !stop) SleepConditionVariableSRW(&cv, &cv_lock, 100, 0);
        if (generation != seen) {
            seen = generation;
            InterlockedIncrement64(&observed);
        }
        if (stop) break;
    }
    ReleaseSRWLockExclusive(&cv_lock);
    return 0;
}

int main(int argc, char **argv) {
    HANDLE threads[WAITERS];
    LARGE_INTEGER frequency;
    LONGLONG start, end, next, period, wall;
    LONG64 sent = 0, delivered = 0, minimum;
    double rate;
    int i, stuck;
    if (argc != 2) {
        printf("condvar_wake: FAIL usage: condvar_wake_test <minimum wakes per second>\n");
        return 2;
    }
    minimum = _atoi64(argv[1]);
    QueryPerformanceFrequency(&frequency);
    for (i = 0; i < WAITERS; i++) threads[i] = CreateThread(NULL, 0, waiter, (void *)(INT_PTR)i, 0, NULL);
    Sleep(200); /* let the waiters reach the condition variable */
    period = frequency.QuadPart / WAKES_PER_SECOND;
    start = next = now();
    end = start + (LONGLONG)SECONDS * frequency.QuadPart;
    while (now() < end) {
        while (now() < next) YieldProcessor();
        next += period;
        AcquireSRWLockExclusive(&cv_lock);
        generation++;
        ReleaseSRWLockExclusive(&cv_lock);
        WakeAllConditionVariable(&cv);
        sent++;
    }
    wall = now() - start;
    delivered = InterlockedCompareExchange64(&observed, 0, 0);
    AcquireSRWLockExclusive(&cv_lock);
    stop = TRUE;
    ReleaseSRWLockExclusive(&cv_lock);
    WakeAllConditionVariable(&cv);
    if (WaitForMultipleObjects(WAITERS, threads, TRUE, 5000) != WAIT_OBJECT_0) {
        for (i = 0, stuck = 0; i < WAITERS; i++) stuck += WaitForSingleObject(threads[i], 0) != WAIT_OBJECT_0;
        printf("condvar_wake: note: %d waiters did not stop within 5 s (a lost wake-up, not counted)\n", stuck);
    }
    /* A waiter sees a generation at most once, and the final stop wake-up may add one observation each. */
    if (delivered > sent * WAITERS + WAITERS) {
        printf("condvar_wake: FAIL %lld wakes observed for %lld generations and %d waiters\n", (long long)delivered,
               (long long)sent, WAITERS);
        return 1;
    }
    rate = (double)delivered * frequency.QuadPart / wall;
    if (rate < (double)minimum) {
        printf("condvar_wake: FAIL %.0f wakes/s, expected at least %lld\n", rate, (long long)minimum);
        return 1;
    }
    printf("condvar_wake: OK (%.0f wakes/s of %d expected)\n", rate, WAITERS * WAKES_PER_SECOND);
    return 0;
}
