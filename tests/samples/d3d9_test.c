/* D3D9 offscreen test: clears a render target, reads it back, exits 0 if the color matches. */
#define COBJMACROS
#include <windows.h>
#include <d3d9.h>
#include <stdio.h>

int main(void)
{
    IDirect3D9 *d3d = Direct3DCreate9(D3D_SDK_VERSION);
    if (!d3d) { puts("Direct3DCreate9 failed"); return 1; }
    WNDCLASSA wc = {0};
    wc.lpfnWndProc = DefWindowProcA; wc.lpszClassName = "gluon_d3d9"; wc.hInstance = GetModuleHandleA(NULL);
    RegisterClassA(&wc);
    HWND hwnd = CreateWindowA("gluon_d3d9", "t", WS_OVERLAPPED, 0, 0, 64, 64, NULL, NULL, wc.hInstance, NULL);

    D3DPRESENT_PARAMETERS pp = {0};
    pp.Windowed = TRUE; pp.SwapEffect = D3DSWAPEFFECT_DISCARD; pp.BackBufferFormat = D3DFMT_UNKNOWN;
    pp.BackBufferWidth = pp.BackBufferHeight = 64; pp.hDeviceWindow = hwnd;
    IDirect3DDevice9 *dev = NULL;
    HRESULT hr = IDirect3D9_CreateDevice(d3d, D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, hwnd,
                                         D3DCREATE_SOFTWARE_VERTEXPROCESSING, &pp, &dev);
    if (FAILED(hr)) { printf("CreateDevice failed: 0x%08lx\n", (unsigned long)hr); return 1; }

    IDirect3DSurface9 *rt = NULL, *sys = NULL;
    IDirect3DDevice9_CreateRenderTarget(dev, 64, 64, D3DFMT_A8R8G8B8, D3DMULTISAMPLE_NONE, 0, TRUE, &rt, NULL);
    IDirect3DDevice9_CreateOffscreenPlainSurface(dev, 64, 64, D3DFMT_A8R8G8B8, D3DPOOL_SYSTEMMEM, &sys, NULL);
    IDirect3DDevice9_SetRenderTarget(dev, 0, rt);
    IDirect3DDevice9_Clear(dev, 0, NULL, D3DCLEAR_TARGET, D3DCOLOR_ARGB(255, 0x33, 0x99, 0xCC), 1.0f, 0);
    if (FAILED(IDirect3DDevice9_GetRenderTargetData(dev, rt, sys))) { puts("GetRenderTargetData failed"); return 1; }
    D3DLOCKED_RECT lr;
    if (FAILED(IDirect3DSurface9_LockRect(sys, &lr, NULL, D3DLOCK_READONLY))) { puts("LockRect failed"); return 1; }
    const unsigned char *p = lr.pBits; /* BGRA */
    int ok = abs(p[2] - 0x33) <= 2 && abs(p[1] - 0x99) <= 2 && abs(p[0] - 0xCC) <= 2;
    printf("pixel RGB = %u %u %u\n", p[2], p[1], p[0]);
    return ok ? 0 : 1;
}
