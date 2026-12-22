/*
 * Win32 message order sample: neither WM_PAINT nor WM_TIMER may keep the other from a thread's windows
 * (docs/adr/0074-expired-timers-wait-for-one-paint.md). A window that invalidates itself while it paints always has a
 * WM_PAINT pending; the Rockstar Games Launcher installer has such a window and ends its install from a timer.
 * Checks, and prints "paint_timer: OK" when all hold:
 *  - a WM_PAINT comes before a timer that expired while it was pending, the order Windows documents;
 *  - the timers of two windows arrive while one of them invalidates itself in every paint;
 *  - a peek that leaves the message in the queue names the message the next removal returns;
 *  - such a window is still painted when timers expire faster than the program handles them.
 */
#include <windows.h>
#include <stdio.h>

#define TIMER_ID 1
#define TIMER_PERIOD_MS 20
/* Longer than the shortest period Windows gives a timer, so that the timer has always expired again. */
#define SLOW_TIMER_WORK_MS 30
#define WANTED_MESSAGES 10
#define DEADLINE_MS 5000

struct window_counts {
    HWND window;
    int paints;
    int timers;
};

static struct window_counts counts[2];
/* Window 0 invalidates itself in every paint while this is set; window 1 only has a timer. */
static BOOL invalidate_in_paint;
static DWORD timer_work_ms;

static LRESULT CALLBACK window_proc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    struct window_counts *count = window == counts[0].window ? &counts[0] : &counts[1];
    switch (message) {
    case WM_PAINT: {
        PAINTSTRUCT paint;
        BeginPaint(window, &paint);
        if (invalidate_in_paint && count == &counts[0]) InvalidateRect(window, NULL, FALSE);
        EndPaint(window, &paint);
        count->paints++;
        return 0;
    }
    case WM_TIMER:
        count->timers++;
        Sleep(timer_work_ms);
        return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
}

static BOOL create_windows(void) {
    WNDCLASSW class = {0};
    class.lpfnWndProc = window_proc;
    class.lpszClassName = L"paint_timer";
    class.hInstance = GetModuleHandleW(NULL);
    if (!RegisterClassW(&class)) return FALSE;
    for (int i = 0; i < 2; i++) {
        counts[i].window =
            CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW, class.lpszClassName, L"paint_timer", WS_POPUP,
                            i * 80, 0, 64, 64, NULL, NULL, class.hInstance, NULL);
        if (!counts[i].window) return FALSE;
        ShowWindow(counts[i].window, SW_SHOWNOACTIVATE);
    }
    return TRUE;
}

static void handle_pending_messages(void) {
    MSG msg;
    while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) DispatchMessageW(&msg);
}

static int check_paint_comes_first(void) {
    MSG msg = {0};
    HWND window = counts[0].window;
    SetTimer(window, TIMER_ID, TIMER_PERIOD_MS, NULL);
    Sleep(TIMER_PERIOD_MS * 5);
    InvalidateRect(window, NULL, FALSE);
    BOOL found = PeekMessageW(&msg, window, 0, 0, PM_REMOVE);
    KillTimer(window, TIMER_ID);
    ValidateRect(window, NULL);
    printf("paint_timer: with both pending the first message is 0x%04x\n", msg.message);
    return found && msg.message == WM_PAINT;
}

/* Runs the message loop until window 0 got the wanted paints and both windows their timers, or the deadline. */
static int check_both_arrive(const char *name, DWORD work_ms) {
    BOOL done = FALSE, peek_matches = TRUE;
    DWORD start = GetTickCount();
    timer_work_ms = work_ms;
    invalidate_in_paint = TRUE;
    for (int i = 0; i < 2; i++) {
        counts[i].paints = counts[i].timers = 0;
        SetTimer(counts[i].window, TIMER_ID, TIMER_PERIOD_MS, NULL);
    }
    InvalidateRect(counts[0].window, NULL, FALSE);
    while (!done && GetTickCount() - start < DEADLINE_MS) {
        MSG peeked, msg;
        if (!PeekMessageW(&peeked, NULL, 0, 0, PM_NOREMOVE)) continue;
        if (!PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) continue;
        /* Input and posted messages may arrive between the two calls; a timer never overtakes a peeked paint. */
        if (peeked.message == WM_PAINT && msg.message == WM_TIMER) peek_matches = FALSE;
        DispatchMessageW(&msg);
        done = counts[0].paints >= WANTED_MESSAGES && counts[0].timers >= WANTED_MESSAGES &&
               counts[1].timers >= WANTED_MESSAGES;
    }
    invalidate_in_paint = FALSE;
    for (int i = 0; i < 2; i++) KillTimer(counts[i].window, TIMER_ID);
    handle_pending_messages();
    printf("paint_timer: %s: %d paints, %d and %d timers%s\n", name, counts[0].paints, counts[0].timers,
           counts[1].timers, peek_matches ? "" : ", a timer overtook a peeked paint");
    return done && peek_matches;
}

int main(void) {
    if (!create_windows()) {
        printf("paint_timer: cannot create the windows (error %lu)\n", GetLastError());
        return 1;
    }
    handle_pending_messages();
    int ok = check_paint_comes_first();
    ok = check_both_arrive("a window that invalidates itself", 0) && ok;
    ok = check_both_arrive("the same with timers that are always due", SLOW_TIMER_WORK_MS) && ok;
    puts(ok ? "paint_timer: OK" : "paint_timer: FAILED");
    return ok ? 0 : 1;
}
