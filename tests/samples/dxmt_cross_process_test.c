/*
 * DXMT cross-process sample. Opens a window with a menu, which puts its client area below its visible rectangle, and a
 * child window in it, then starts itself as a second process that creates a D3D11 swapchain on the child window and one
 * on the top-level window, presents a frame in each and releases it. For each of the two it prints a "marker:" line with
 * the place its layer must take, relative to the top-level window, which has no frame. scripts/smoke.sh runs it with
 * WINEDEBUG=+macdrv and compares those lines with winemac's traces.
 *
 * Usage: dxmt_cross_process_test.exe. Exits 0 when the second process created both swapchains and presented in them.
 * The second process is run as: dxmt_cross_process_test.exe render <child window> <top-level window>.
 */
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define RENDER_TIMEOUT_MS 60000

/* Per-monitor aware, so that the window rectangles are the raw ones winemac traces. */
static void set_per_monitor_aware(void) {
    typedef BOOL(WINAPI * set_context_fn)(HANDLE);
    set_context_fn set_context = (set_context_fn)(void *)GetProcAddress(GetModuleHandleW(L"user32.dll"),
                                                                        "SetProcessDpiAwarenessContext");
    if (set_context) set_context((HANDLE)-4); /* DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 */
}

static BOOL present_in(ID3D11Device *device, ID3D11DeviceContext *context, HWND window) {
    static const float red[4] = {1.0f, 0.0f, 0.0f, 1.0f};
    IDXGIDevice *dxgi_device = NULL;
    IDXGIAdapter *adapter = NULL;
    IDXGIFactory *factory = NULL;
    IDXGISwapChain *swapchain = NULL;
    ID3D11Texture2D *buffer = NULL;
    ID3D11RenderTargetView *view = NULL;
    DXGI_SWAP_CHAIN_DESC desc = {0};
    BOOL presented = FALSE;

    desc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    desc.BufferCount = 2;
    desc.OutputWindow = window;
    desc.Windowed = TRUE;
    desc.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    if (SUCCEEDED(ID3D11Device_QueryInterface(device, &IID_IDXGIDevice, (void **)&dxgi_device)) &&
        SUCCEEDED(IDXGIDevice_GetAdapter(dxgi_device, &adapter)) &&
        SUCCEEDED(IDXGIAdapter_GetParent(adapter, &IID_IDXGIFactory, (void **)&factory)) &&
        SUCCEEDED(IDXGIFactory_CreateSwapChain(factory, (IUnknown *)device, &desc, &swapchain)) &&
        SUCCEEDED(IDXGISwapChain_GetBuffer(swapchain, 0, &IID_ID3D11Texture2D, (void **)&buffer)) &&
        SUCCEEDED(ID3D11Device_CreateRenderTargetView(device, (ID3D11Resource *)buffer, NULL, &view))) {
        ID3D11DeviceContext_ClearRenderTargetView(context, view, red);
        presented = SUCCEEDED(IDXGISwapChain_Present(swapchain, 0, 0));
    }
    if (view) ID3D11RenderTargetView_Release(view);
    if (buffer) ID3D11Texture2D_Release(buffer);
    if (swapchain) IDXGISwapChain_Release(swapchain);
    if (factory) IDXGIFactory_Release(factory);
    if (adapter) IDXGIAdapter_Release(adapter);
    if (dxgi_device) IDXGIDevice_Release(dxgi_device);
    return presented;
}

/* The second process: presents in the first one's windows. */
static int render(HWND child, HWND top) {
    ID3D11Device *device = NULL;
    ID3D11DeviceContext *context = NULL;
    int status = 0;

    if (FAILED(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &device, NULL,
                                 &context))) {
        puts("dxmt_cross_process: D3D11CreateDevice failed");
        return 1;
    }
    if (!present_in(device, context, child)) {
        puts("dxmt_cross_process: no swapchain on the other process's child window");
        status = 1;
    } else if (!present_in(device, context, top)) {
        puts("dxmt_cross_process: no swapchain on the other process's top-level window");
        status = 1;
    }
    ID3D11DeviceContext_Release(context);
    ID3D11Device_Release(device);
    return status;
}

static void print_expected_layer(HWND window, HWND top) {
    RECT rect, top_rect;
    POINT origin = {0, 0};

    GetClientRect(window, &rect);
    ClientToScreen(window, &origin);
    GetWindowRect(top, &top_rect);
    OffsetRect(&rect, origin.x - top_rect.left, origin.y - top_rect.top);
    printf("marker: layer expected at (%ld,%ld)-(%ld,%ld)\n", rect.left, rect.top, rect.right, rect.bottom);
    fflush(stdout);
}

/* Runs the second process to its end, dispatching the messages its driver posts to these windows. */
static int run_renderer(HWND child, HWND top) {
    WCHAR path[MAX_PATH], command[MAX_PATH + 64];
    STARTUPINFOW startup = {sizeof(startup)};
    PROCESS_INFORMATION process;
    DWORD start, status = 1;
    MSG message;

    GetModuleFileNameW(NULL, path, MAX_PATH);
    swprintf(command, ARRAYSIZE(command), L"\"%ls\" render %Iu %Iu", path, (ULONG_PTR)child, (ULONG_PTR)top);
    if (!CreateProcessW(path, command, NULL, NULL, TRUE, 0, NULL, NULL, &startup, &process)) {
        puts("dxmt_cross_process: cannot start the second process");
        return 1;
    }
    start = GetTickCount();
    do {
        while (PeekMessageW(&message, NULL, 0, 0, PM_REMOVE)) DispatchMessageW(&message);
    } while (MsgWaitForMultipleObjects(1, &process.hProcess, FALSE, 100, QS_ALLINPUT) != WAIT_OBJECT_0 &&
             GetTickCount() - start < RENDER_TIMEOUT_MS);
    if (WaitForSingleObject(process.hProcess, 0) != WAIT_OBJECT_0) {
        puts("dxmt_cross_process: the second process did not end");
        TerminateProcess(process.hProcess, 1);
    } else {
        GetExitCodeProcess(process.hProcess, &status);
    }
    while (PeekMessageW(&message, NULL, 0, 0, PM_REMOVE)) DispatchMessageW(&message);
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    return (int)status;
}

int main(int argc, char **argv) {
    WNDCLASSW cls = {0};
    HMENU menu;
    HWND top, child;
    POINT origin = {0, 0};
    RECT top_rect;
    int status;

    set_per_monitor_aware();
    if (argc == 4 && !strcmp(argv[1], "render"))
        return render((HWND)(ULONG_PTR)strtoull(argv[2], NULL, 10), (HWND)(ULONG_PTR)strtoull(argv[3], NULL, 10));

    cls.lpfnWndProc = DefWindowProcW;
    cls.hInstance = GetModuleHandleW(NULL);
    cls.lpszClassName = L"GluonDxmtCrossProcess";
    RegisterClassW(&cls);
    menu = CreateMenu();
    AppendMenuW(menu, MF_STRING, 1, L"Menu");
    top = CreateWindowExW(0, cls.lpszClassName, L"dxmt cross-process sample", WS_POPUP | WS_VISIBLE, 100, 100, 400, 300,
                          NULL, menu, cls.hInstance, NULL);
    child = top ? CreateWindowExW(0, cls.lpszClassName, NULL, WS_CHILD | WS_VISIBLE, 50, 40, 200, 100, top, NULL,
                                  cls.hInstance, NULL)
                : NULL;
    if (!child) {
        puts("dxmt_cross_process: cannot create the windows");
        return 1;
    }
    ClientToScreen(top, &origin);
    GetWindowRect(top, &top_rect);
    if (origin.y == top_rect.top) {
        puts("dxmt_cross_process: the menu takes no space in the window");
        return 1;
    }
    print_expected_layer(child, top);
    print_expected_layer(top, top);
    status = run_renderer(child, top);
    DestroyWindow(top);
    return status;
}
