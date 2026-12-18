/*
 * Spin lock contention sample. Four threads take a Wine-style spin lock (a compare-exchange loop with YieldProcessor,
 * released with an exchange) for two seconds, holding it about 20 ns and working about 1 us outside it, as the locks of
 * Wine's synchronization code and of games do. Under an x86 emulator that does not use the host's atomic instructions
 * this collapses to a fraction of the rate. Usage: spinlock_contention_test <minimum acquisitions per second>. Built
 * as 32-bit. Prints "spinlock_contention: OK" and exits 0 when the lock stayed correct and the rate reached the
 * minimum; otherwise the last line says what is wrong, and the exit code is 1.
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

#define THREADS 4
#define SECONDS 2

static LONG lock;
static volatile LONG stop;
static volatile LONG64 protected_counter;
static LONG64 acquisitions[THREADS];
static volatile LONG sink;
static LONGLONG spins_per_us;

static void spin(LONGLONG count) {
    LONGLONG i;
    for (i = 0; i < count; i++) sink = (LONG)i;
}

static LONGLONG now(void) {
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    return t.QuadPart;
}

static void calibrate(LONGLONG frequency) {
    LONGLONG start = now(), elapsed;
    spin(2000000);
    elapsed = now() - start;
    spins_per_us = elapsed ? 2000000 * frequency / elapsed / 1000000 : 1;
    if (spins_per_us < 1) spins_per_us = 1;
}

static DWORD WINAPI worker(void *arg) {
    int me = (int)(INT_PTR)arg;
    LONG64 count = 0;
    while (!stop) {
        while (InterlockedCompareExchange(&lock, -1, 0)) YieldProcessor();
        protected_counter++;
        spin(spins_per_us / 50);
        InterlockedExchange(&lock, 0);
        count++;
        spin(spins_per_us);
    }
    acquisitions[me] = count;
    return 0;
}

int main(int argc, char **argv) {
    HANDLE threads[THREADS];
    LARGE_INTEGER frequency;
    LONGLONG start, wall;
    LONG64 total = 0, minimum;
    double rate;
    int i;
    if (argc != 2) {
        printf("spinlock_contention: FAIL usage: spinlock_contention_test <minimum acquisitions per second>\n");
        return 2;
    }
    minimum = _atoi64(argv[1]);
    QueryPerformanceFrequency(&frequency);
    calibrate(frequency.QuadPart);
    start = now();
    for (i = 0; i < THREADS; i++) threads[i] = CreateThread(NULL, 0, worker, (void *)(INT_PTR)i, 0, NULL);
    Sleep(SECONDS * 1000);
    stop = 1;
    if (WaitForMultipleObjects(THREADS, threads, TRUE, 30000) != WAIT_OBJECT_0) {
        printf("spinlock_contention: FAIL the threads did not stop within 30 s\n");
        return 1;
    }
    wall = now() - start;
    for (i = 0; i < THREADS; i++) total += acquisitions[i];
    rate = (double)total * frequency.QuadPart / wall;
    if (protected_counter != total) {
        printf("spinlock_contention: FAIL the lock lost updates (%lld counted, %lld acquired)\n",
               (long long)protected_counter, (long long)total);
        return 1;
    }
    if (rate < (double)minimum) {
        printf("spinlock_contention: FAIL %.0f acquisitions/s, expected at least %lld\n", rate, (long long)minimum);
        return 1;
    }
    printf("spinlock_contention: OK (%.0f acquisitions/s)\n", rate);
    return 0;
}
