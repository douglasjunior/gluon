/*
 * Fullscreen crash sample. Opens a borderless, topmost window that covers the whole primary monitor, as games do for
 * fullscreen, keeps it up for a moment and then crashes with a null write. Wine's debugger (winedbg --auto) answers the
 * crash with a "Program Error" dialog and a backtrace, so the sample shows whether a new top-level window of another
 * process comes up in front of a fullscreen one, and where the backtrace is written.
 *
 * Usage: fullscreen_crash_test.exe [hold-milliseconds [normal]]   (default 1500; "normal" leaves out WS_EX_TOPMOST,
 * which D3D fullscreen windows have). Prints "fullscreen_crash: crashing" just
 * before the crash and exits with the crash's status; "fullscreen_crash: survived" means the crash did not happen.
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define DEFAULT_HOLD_MS 1500

static LRESULT CALLBACK window_proc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == WM_DESTROY) PostQuitMessage(0);
    return DefWindowProcW(window, message, wparam, lparam);
}

static HWND create_fullscreen_window(BOOL topmost) {
    WNDCLASSW cls = {0};
    cls.lpfnWndProc = window_proc;
    cls.hInstance = GetModuleHandleW(NULL);
    cls.hbrBackground = (HBRUSH)GetStockObject(BLACK_BRUSH);
    cls.lpszClassName = L"GluonFullscreenCrash";
    if (!RegisterClassW(&cls)) return NULL;
    return CreateWindowExW(topmost ? WS_EX_TOPMOST : 0, cls.lpszClassName, L"fullscreen crash sample", WS_POPUP | WS_VISIBLE, 0, 0,
                           GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN), NULL, NULL,
                           cls.hInstance, NULL);
}

/* Handles window messages for the given time, so the window is shown and gets the foreground like a game's. */
static void pump_messages(DWORD milliseconds) {
    DWORD end = GetTickCount() + milliseconds;
    MSG message;
    while (GetTickCount() < end) {
        while (PeekMessageW(&message, NULL, 0, 0, PM_REMOVE)) DispatchMessageW(&message);
        Sleep(10);
    }
}

int main(int argc, char **argv) {
    DWORD hold = argc > 1 ? (DWORD)atoi(argv[1]) : DEFAULT_HOLD_MS;
    BOOL topmost = !(argc > 2 && !strcmp(argv[2], "normal"));
    HWND window = create_fullscreen_window(topmost);
    if (!window) {
        printf("fullscreen_crash: cannot create the window (error %lu)\n", GetLastError());
        return 2;
    }
    SetForegroundWindow(window);
    pump_messages(hold);
    printf("fullscreen_crash: crashing\n");
    fflush(stdout);
    *(volatile int *)0 = 1;
    printf("fullscreen_crash: survived\n");
    return 0;
}
