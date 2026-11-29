/* D3D11 offscreen test: clears a render target, reads it back, exits 0 if the color matches. */
#define COBJMACROS
#include <d3d11.h>
#include <stdio.h>

int main(void)
{
    ID3D11Device *dev = NULL;
    ID3D11DeviceContext *ctx = NULL;
    D3D_FEATURE_LEVEL fl;
    HRESULT hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0,
                                   D3D11_SDK_VERSION, &dev, &fl, &ctx);
    if (FAILED(hr)) { printf("D3D11CreateDevice failed: 0x%08lx\n", (unsigned long)hr); return 1; }

    IDXGIDevice *dxgi_dev = NULL;
    if (SUCCEEDED(ID3D11Device_QueryInterface(dev, &IID_IDXGIDevice, (void **)&dxgi_dev))) {
        IDXGIAdapter *ad = NULL;
        DXGI_ADAPTER_DESC ad_desc;
        if (SUCCEEDED(IDXGIDevice_GetAdapter(dxgi_dev, &ad)) && SUCCEEDED(IDXGIAdapter_GetDesc(ad, &ad_desc))) {
            wprintf(L"adapter: %ls (vendor 0x%04x)\n", ad_desc.Description, ad_desc.VendorId);
            IDXGIAdapter_Release(ad);
        }
        IDXGIDevice_Release(dxgi_dev);
    }

    D3D11_TEXTURE2D_DESC d = {0};
    d.Width = d.Height = 64; d.MipLevels = d.ArraySize = 1;
    d.Format = DXGI_FORMAT_R8G8B8A8_UNORM; d.SampleDesc.Count = 1;
    d.Usage = D3D11_USAGE_DEFAULT; d.BindFlags = D3D11_BIND_RENDER_TARGET;
    ID3D11Texture2D *rt = NULL, *st = NULL;
    if (FAILED(ID3D11Device_CreateTexture2D(dev, &d, NULL, &rt))) { puts("create RT failed"); return 1; }
    d.Usage = D3D11_USAGE_STAGING; d.BindFlags = 0; d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    if (FAILED(ID3D11Device_CreateTexture2D(dev, &d, NULL, &st))) { puts("create staging failed"); return 1; }

    ID3D11RenderTargetView *rtv = NULL;
    if (FAILED(ID3D11Device_CreateRenderTargetView(dev, (ID3D11Resource *)rt, NULL, &rtv))) { puts("RTV failed"); return 1; }
    const float color[4] = {0.2f, 0.6f, 0.8f, 1.0f};
    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, color);
    ID3D11DeviceContext_CopyResource(ctx, (ID3D11Resource *)st, (ID3D11Resource *)rt);

    D3D11_MAPPED_SUBRESOURCE m;
    if (FAILED(ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)st, 0, D3D11_MAP_READ, 0, &m))) { puts("Map failed"); return 1; }
    const unsigned char *p = m.pData;
    int ok = abs(p[0] - 51) <= 2 && abs(p[1] - 153) <= 2 && abs(p[2] - 204) <= 2 && p[3] == 255;
    printf("pixel RGBA = %u %u %u %u (feature level 0x%x)\n", p[0], p[1], p[2], p[3], fl);
    return ok ? 0 : 1;
}
