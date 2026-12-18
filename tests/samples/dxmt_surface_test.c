/*
 * DXMT surface sample. Opens a borderless window the size of a virtual display mode, creates a DXMT swapchain in it,
 * changes the display mode twice (EmulateModeset makes the changes virtual), then re-creates the swapchain. After
 * each step it prints a "marker:" line, and first the monitor rectangle of the unchanged display. The two modes have
 * the display's aspect ratio, so a window of either fills the display: the rectangle is what win32u must give the
 * swapchain's surface as its monitor_rect after each mode change.
 * scripts/smoke.sh runs it with WINEDEBUG=+win and compares those lines with win32u's client surface traces.
 *
 * Usage: dxmt_surface_test.exe. Exits 0 when every step worked.
 */
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <stdio.h>

struct mode {
    DWORD width, height;
};

static LRESULT CALLBACK window_proc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    return DefWindowProcW(window, message, wparam, lparam);
}

static void pump_messages(DWORD milliseconds) {
    DWORD end = GetTickCount() + milliseconds;
    MSG message;
    while (GetTickCount() < end) {
        while (PeekMessageW(&message, NULL, 0, 0, PM_REMOVE)) DispatchMessageW(&message);
        Sleep(10);
    }
}

static void marker(const char *text) {
    printf("marker: %s\n", text);
    fflush(stdout);
}

/* Per-monitor aware, so that the window's rectangles are the raw ones win32u maps virtual rectangles to. */
static void set_per_monitor_aware(void) {
    typedef BOOL(WINAPI * set_context_fn)(HANDLE);
    set_context_fn set_context = (set_context_fn)(void *)GetProcAddress(GetModuleHandleW(L"user32.dll"),
                                                                        "SetProcessDpiAwarenessContext");
    if (set_context) set_context((HANDLE)-4); /* DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 */
}

/* The two largest smaller modes with the display's aspect ratio (within one percent). */
static BOOL pick_modes(const DEVMODEW *native, struct mode picked[2]) {
    DEVMODEW dm = {0};
    double native_aspect = (double)native->dmPelsWidth / native->dmPelsHeight, best_score[2] = {1e12, 1e12};
    DWORD i;
    dm.dmSize = sizeof(dm);
    picked[0] = picked[1] = (struct mode){0, 0};
    for (i = 0; EnumDisplaySettingsW(NULL, i, &dm); i++) {
        double aspect = (double)dm.dmPelsWidth / dm.dmPelsHeight, score;
        int slot;
        if (dm.dmBitsPerPel != 32 || dm.dmPelsWidth >= native->dmPelsWidth || dm.dmPelsHeight >= native->dmPelsHeight)
            continue;
        if (aspect > native_aspect * 1.01 || aspect < native_aspect / 1.01) continue;
        score = -(double)dm.dmPelsWidth * dm.dmPelsHeight;
        if (picked[0].width == dm.dmPelsWidth && picked[0].height == dm.dmPelsHeight) continue;
        if (picked[1].width == dm.dmPelsWidth && picked[1].height == dm.dmPelsHeight) continue;
        slot = score < best_score[0] ? 0 : score < best_score[1] ? 1 : -1;
        if (slot < 0) continue;
        if (slot == 0) {
            best_score[1] = best_score[0];
            picked[1] = picked[0];
        }
        best_score[slot] = score;
        picked[slot] = (struct mode){dm.dmPelsWidth, dm.dmPelsHeight};
    }
    return picked[0].width && picked[1].width;
}

static BOOL apply_mode(HWND window, const DEVMODEW *native, struct mode mode) {
    DEVMODEW dm = *native;
    dm.dmPelsWidth = mode.width;
    dm.dmPelsHeight = mode.height;
    dm.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL;
    if (ChangeDisplaySettingsExW(NULL, &dm, NULL, CDS_FULLSCREEN, NULL) != DISP_CHANGE_SUCCESSFUL) return FALSE;
    SetWindowPos(window, HWND_TOPMOST, 0, 0, (int)mode.width, (int)mode.height, SWP_SHOWWINDOW);
    pump_messages(300);
    return TRUE;
}

/* The monitor's rectangle, in the format of Wine's wine_dbgstr_rect, which the win32u traces use. */
static void print_monitor_rect(const char *step, HWND window) {
    MONITORINFO info = {sizeof(info)};
    GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTOPRIMARY), &info);
    printf("marker: %s monitor rect (%ld,%ld)-(%ld,%ld)\n", step, info.rcMonitor.left, info.rcMonitor.top,
           info.rcMonitor.right, info.rcMonitor.bottom);
    fflush(stdout);
}

static IDXGISwapChain *create_swapchain(ID3D11Device *device, HWND window, struct mode mode) {
    IDXGIDevice *dxgi_device = NULL;
    IDXGIAdapter *adapter = NULL;
    IDXGIFactory *factory = NULL;
    IDXGISwapChain *swapchain = NULL;
    DXGI_SWAP_CHAIN_DESC desc = {0};
    desc.BufferDesc.Width = mode.width;
    desc.BufferDesc.Height = mode.height;
    desc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    desc.BufferCount = 2;
    desc.OutputWindow = window;
    desc.Windowed = TRUE;
    desc.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    if (SUCCEEDED(ID3D11Device_QueryInterface(device, &IID_IDXGIDevice, (void **)&dxgi_device)) &&
        SUCCEEDED(IDXGIDevice_GetAdapter(dxgi_device, &adapter)) &&
        SUCCEEDED(IDXGIAdapter_GetParent(adapter, &IID_IDXGIFactory, (void **)&factory)))
        IDXGIFactory_CreateSwapChain(factory, (IUnknown *)device, &desc, &swapchain);
    if (factory) IDXGIFactory_Release(factory);
    if (adapter) IDXGIAdapter_Release(adapter);
    if (dxgi_device) IDXGIDevice_Release(dxgi_device);
    if (swapchain) IDXGISwapChain_Present(swapchain, 0, 0);
    return swapchain;
}

int main(void) {
    DEVMODEW native = {0};
    struct mode modes[2];
    WNDCLASSW cls = {0};
    ID3D11Device *device = NULL;
    IDXGISwapChain *swapchain;
    HWND window;

    set_per_monitor_aware();
    native.dmSize = sizeof(native);
    if (!EnumDisplaySettingsW(NULL, ENUM_CURRENT_SETTINGS, &native) || !pick_modes(&native, modes)) {
        puts("dxmt_surface: the display has no two smaller modes of its aspect ratio");
        return 1;
    }
    printf("dxmt_surface: native %lux%lu, modes %lux%lu and %lux%lu\n", native.dmPelsWidth, native.dmPelsHeight,
           modes[0].width, modes[0].height, modes[1].width, modes[1].height);

    cls.lpfnWndProc = window_proc;
    cls.hInstance = GetModuleHandleW(NULL);
    cls.lpszClassName = L"GluonDxmtSurface";
    RegisterClassW(&cls);
    window = CreateWindowExW(WS_EX_TOPMOST, cls.lpszClassName, L"dxmt surface sample", WS_POPUP | WS_VISIBLE, 0, 0,
                             (int)modes[0].width, (int)modes[0].height, NULL, NULL, cls.hInstance, NULL);
    if (!window) {
        puts("dxmt_surface: cannot create the window");
        return 1;
    }
    pump_messages(200);
    print_monitor_rect("display", window);

    if (FAILED(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &device, NULL,
                                 NULL))) {
        puts("dxmt_surface: D3D11CreateDevice failed");
        return 1;
    }
    if (!(swapchain = create_swapchain(device, window, modes[0]))) {
        puts("dxmt_surface: the swapchain was not created");
        return 1;
    }
    marker("swapchain 1 created");

    if (!apply_mode(window, &native, modes[0])) {
        puts("dxmt_surface: ChangeDisplaySettings failed");
        return 1;
    }
    marker("mode A applied");
    if (!apply_mode(window, &native, modes[1])) {
        puts("dxmt_surface: ChangeDisplaySettings failed");
        return 1;
    }
    marker("mode B applied");

    IDXGISwapChain_Release(swapchain);
    marker("swapchain 1 released");
    if (!(swapchain = create_swapchain(device, window, modes[1]))) {
        puts("dxmt_surface: the second swapchain was not created");
        return 1;
    }
    marker("swapchain 2 created");
    IDXGISwapChain_Release(swapchain);
    marker("swapchain 2 released");

    ChangeDisplaySettingsExW(NULL, NULL, NULL, 0, NULL);
    DestroyWindow(window);
    marker("window destroyed");
    ID3D11Device_Release(device);
    return 0;
}
