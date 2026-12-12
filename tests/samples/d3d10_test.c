/* D3D10 offscreen test: creates a device through d3d10.dll, clears a render target and reads it back. Also calls
 * d3d10_1.dll's D3D10CreateBlob, which forwards to d3d10.dll, and D3D10CreateDevice1. Exits 0 if all of it works. */
#define COBJMACROS
#include <d3d10_1.h>
#include <d3d10misc.h>
#include <stdio.h>
#include <stdlib.h>

typedef HRESULT (WINAPI *create_blob_fn)(SIZE_T, ID3D10Blob **);
typedef HRESULT (WINAPI *create_device1_fn)(IDXGIAdapter *, D3D10_DRIVER_TYPE, HMODULE, UINT, D3D10_FEATURE_LEVEL1,
                                            UINT, ID3D10Device1 **);

/* d3d10_1.dll forwards its effect and blob exports to d3d10.dll; the forward is resolved when the export is looked up. */
static int check_d3d10_1(void)
{
    HMODULE mod = LoadLibraryA("d3d10_1.dll");
    if (!mod) { puts("LoadLibrary d3d10_1.dll failed"); return 1; }

    create_blob_fn create_blob = (create_blob_fn)(void *)GetProcAddress(mod, "D3D10CreateBlob");
    if (!create_blob) { puts("d3d10_1.D3D10CreateBlob (forward to d3d10.dll) not found"); return 1; }
    ID3D10Blob *blob = NULL;
    if (FAILED(create_blob(16, &blob)) || ID3D10Blob_GetBufferSize(blob) != 16) { puts("D3D10CreateBlob failed"); return 1; }
    ID3D10Blob_Release(blob);

    create_device1_fn create_device1 = (create_device1_fn)(void *)GetProcAddress(mod, "D3D10CreateDevice1");
    if (!create_device1) { puts("D3D10CreateDevice1 not found"); return 1; }
    ID3D10Device1 *dev1 = NULL;
    HRESULT hr = create_device1(NULL, D3D10_DRIVER_TYPE_HARDWARE, NULL, 0, D3D10_FEATURE_LEVEL_10_0,
                                D3D10_1_SDK_VERSION, &dev1);
    if (FAILED(hr)) { printf("D3D10CreateDevice1 failed: 0x%08lx\n", (unsigned long)hr); return 1; }
    ID3D10Device1_Release(dev1);
    return 0;
}

int main(void)
{
    ID3D10Device *dev = NULL;
    HRESULT hr = D3D10CreateDevice(NULL, D3D10_DRIVER_TYPE_HARDWARE, NULL, 0, D3D10_SDK_VERSION, &dev);
    if (FAILED(hr)) { printf("D3D10CreateDevice failed: 0x%08lx\n", (unsigned long)hr); return 1; }

    D3D10_TEXTURE2D_DESC d = {0};
    d.Width = d.Height = 64; d.MipLevels = d.ArraySize = 1;
    d.Format = DXGI_FORMAT_R8G8B8A8_UNORM; d.SampleDesc.Count = 1;
    d.Usage = D3D10_USAGE_DEFAULT; d.BindFlags = D3D10_BIND_RENDER_TARGET;
    ID3D10Texture2D *rt = NULL, *st = NULL;
    if (FAILED(ID3D10Device_CreateTexture2D(dev, &d, NULL, &rt))) { puts("create RT failed"); return 1; }
    d.Usage = D3D10_USAGE_STAGING; d.BindFlags = 0; d.CPUAccessFlags = D3D10_CPU_ACCESS_READ;
    if (FAILED(ID3D10Device_CreateTexture2D(dev, &d, NULL, &st))) { puts("create staging failed"); return 1; }

    ID3D10RenderTargetView *rtv = NULL;
    if (FAILED(ID3D10Device_CreateRenderTargetView(dev, (ID3D10Resource *)rt, NULL, &rtv))) { puts("RTV failed"); return 1; }
    const float color[4] = {0.2f, 0.6f, 0.8f, 1.0f};
    ID3D10Device_ClearRenderTargetView(dev, rtv, color);
    ID3D10Device_CopyResource(dev, (ID3D10Resource *)st, (ID3D10Resource *)rt);

    D3D10_MAPPED_TEXTURE2D m;
    if (FAILED(ID3D10Texture2D_Map(st, 0, D3D10_MAP_READ, 0, &m))) { puts("Map failed"); return 1; }
    const unsigned char *p = m.pData;
    int ok = abs(p[0] - 51) <= 2 && abs(p[1] - 153) <= 2 && abs(p[2] - 204) <= 2 && p[3] == 255;
    printf("pixel RGBA = %u %u %u %u\n", p[0], p[1], p[2], p[3]);
    if (!ok) return 1;
    return check_d3d10_1();
}
