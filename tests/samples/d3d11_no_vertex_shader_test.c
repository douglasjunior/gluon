/*
 * D3D11 test of draw calls issued with no vertex shader bound. Direct3D drops such a draw (the debug layer reports an
 * error, the runtime goes on), and games can issue them. DXMT builds a render pipeline for every draw, and once crashed
 * on the missing vertex shader. Verdict: each kind of draw returns, the render target is untouched, and a draw with the
 * vertex shader bound afterwards still renders. Exits 0 when so.
 */
#define COBJMACROS
#include <d3d11.h>
#include <d3dcompiler.h>
#include <stdio.h>
#include <string.h>
#include <windows.h>

#define TARGET_SIZE 64
#define BLACK 0xFF000000u /* ABGR of the clear color */
#define RED 0xFF0000FFu   /* ABGR of what the pixel shader returns */

static const char shader[] =
    "float4 vs(float2 pos : POSITION) : SV_Position { return float4(pos, 0, 1); }\n"
    "float4 ps(float4 pos : SV_Position) : SV_Target { return float4(1, 0, 0, 1); }\n";

typedef HRESULT(WINAPI *compile_fn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *, ID3DInclude *,
                                    const char *, const char *, UINT, UINT, ID3DBlob **, ID3DBlob **);

static ID3DBlob *compile(compile_fn fn, const char *entry, const char *target)
{
    ID3DBlob *code = NULL, *errors = NULL;
    if (FAILED(fn(shader, sizeof(shader) - 1, NULL, NULL, NULL, entry, target, 0, 0, &code, &errors))) {
        if (errors) puts((const char *)ID3D10Blob_GetBufferPointer(errors));
        return NULL;
    }
    return code;
}

/* The color of the first pixel of the render target, after the commands so far have run. */
static int first_pixel(ID3D11DeviceContext *ctx, ID3D11Texture2D *target, ID3D11Texture2D *staging, UINT *pixel)
{
    D3D11_MAPPED_SUBRESOURCE m;
    ID3D11DeviceContext_CopyResource(ctx, (ID3D11Resource *)staging, (ID3D11Resource *)target);
    if (FAILED(ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)staging, 0, D3D11_MAP_READ, 0, &m))) return 0;
    *pixel = *(const UINT *)m.pData;
    ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)staging, 0);
    return 1;
}

static int expect_pixel(const char *when, ID3D11DeviceContext *ctx, ID3D11Texture2D *target, ID3D11Texture2D *staging,
                        UINT expected)
{
    UINT pixel = 0;
    if (!first_pixel(ctx, target, staging, &pixel)) { printf("%s: Map failed\n", when); return 0; }
    printf("%s: pixel %08X (expected %08X)\n", when, pixel, expected);
    return pixel == expected;
}

int main(void)
{
    ID3D11Device *dev = NULL;
    ID3D11DeviceContext *ctx = NULL;
    D3D_FEATURE_LEVEL fl;
    HMODULE compiler = LoadLibraryA("d3dcompiler_47.dll");
    compile_fn d3d_compile = compiler ? (compile_fn)(void *)GetProcAddress(compiler, "D3DCompile") : NULL;
    if (!d3d_compile) { puts("d3dcompiler_47.D3DCompile not found"); return 1; }
    if (FAILED(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &dev, &fl, &ctx))) {
        puts("D3D11CreateDevice failed");
        return 1;
    }

    ID3DBlob *vs_code = compile(d3d_compile, "vs", "vs_4_0"), *ps_code = compile(d3d_compile, "ps", "ps_4_0");
    if (!vs_code || !ps_code) { puts("shader compile failed"); return 1; }
    ID3D11VertexShader *vs = NULL;
    ID3D11PixelShader *ps = NULL;
    ID3D11InputLayout *layout = NULL;
    const D3D11_INPUT_ELEMENT_DESC elements[] = {
        {"POSITION", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
    };
    if (FAILED(ID3D11Device_CreateVertexShader(dev, ID3D10Blob_GetBufferPointer(vs_code), ID3D10Blob_GetBufferSize(vs_code), NULL, &vs)) ||
        FAILED(ID3D11Device_CreatePixelShader(dev, ID3D10Blob_GetBufferPointer(ps_code), ID3D10Blob_GetBufferSize(ps_code), NULL, &ps)) ||
        FAILED(ID3D11Device_CreateInputLayout(dev, elements, 1, ID3D10Blob_GetBufferPointer(vs_code), ID3D10Blob_GetBufferSize(vs_code), &layout))) {
        puts("shader or layout creation failed");
        return 1;
    }

    D3D11_TEXTURE2D_DESC td = {0};
    td.Width = td.Height = TARGET_SIZE; td.MipLevels = td.ArraySize = 1;
    td.Format = DXGI_FORMAT_R8G8B8A8_UNORM; td.SampleDesc.Count = 1;
    td.Usage = D3D11_USAGE_DEFAULT; td.BindFlags = D3D11_BIND_RENDER_TARGET;
    ID3D11Texture2D *target = NULL, *staging = NULL;
    ID3D11RenderTargetView *rtv = NULL;
    if (FAILED(ID3D11Device_CreateTexture2D(dev, &td, NULL, &target)) ||
        FAILED(ID3D11Device_CreateRenderTargetView(dev, (ID3D11Resource *)target, NULL, &rtv))) {
        puts("render target creation failed");
        return 1;
    }
    td.Usage = D3D11_USAGE_STAGING; td.BindFlags = 0; td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    if (FAILED(ID3D11Device_CreateTexture2D(dev, &td, NULL, &staging))) { puts("staging creation failed"); return 1; }

    /* One clockwise (front-facing) triangle that covers the render target, with and without an index buffer. */
    const float triangle[6] = {-1.f, -1.f, -1.f, 3.f, 3.f, -1.f};
    const UINT16 indices[3] = {0, 1, 2};
    D3D11_BUFFER_DESC bd = {0};
    D3D11_SUBRESOURCE_DATA init = {triangle, 0, 0};
    ID3D11Buffer *vb = NULL, *ib = NULL;
    bd.ByteWidth = sizeof(triangle); bd.Usage = D3D11_USAGE_DEFAULT; bd.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    if (FAILED(ID3D11Device_CreateBuffer(dev, &bd, &init, &vb))) { puts("vertex buffer creation failed"); return 1; }
    bd.ByteWidth = sizeof(indices); bd.BindFlags = D3D11_BIND_INDEX_BUFFER; init.pSysMem = indices;
    if (FAILED(ID3D11Device_CreateBuffer(dev, &bd, &init, &ib))) { puts("index buffer creation failed"); return 1; }

    const D3D11_VIEWPORT vp = {0, 0, TARGET_SIZE, TARGET_SIZE, 0, 1};
    const float black[4] = {0, 0, 0, 1};
    const UINT stride = 8, offset = 0;
    ID3D11DeviceContext_RSSetViewports(ctx, 1, &vp);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, &rtv, NULL);
    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, black);
    ID3D11DeviceContext_IASetInputLayout(ctx, layout);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ID3D11DeviceContext_IASetVertexBuffers(ctx, 0, 1, &vb, &stride, &offset);
    ID3D11DeviceContext_IASetIndexBuffer(ctx, ib, DXGI_FORMAT_R16_UINT, 0);
    ID3D11DeviceContext_PSSetShader(ctx, ps, NULL, 0);

    /* No vertex shader has been bound yet. */
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    ID3D11DeviceContext_DrawIndexed(ctx, 3, 0, 0);
    ID3D11DeviceContext_DrawInstanced(ctx, 3, 2, 0, 0);
    ID3D11DeviceContext_DrawIndexedInstanced(ctx, 3, 2, 0, 0, 0);
    ID3D11DeviceContext_Flush(ctx);
    int ok = expect_pixel("draws without a vertex shader", ctx, target, staging, BLACK);

    ID3D11DeviceContext_VSSetShader(ctx, vs, NULL, 0);
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    ok = expect_pixel("draw with the vertex shader", ctx, target, staging, RED) && ok;

    /* The vertex shader is unbound after a draw has built the pipeline that uses it. */
    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, black);
    ID3D11DeviceContext_VSSetShader(ctx, NULL, NULL, 0);
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    ID3D11DeviceContext_DrawIndexed(ctx, 3, 0, 0);
    ok = expect_pixel("draws after the vertex shader was unbound", ctx, target, staging, BLACK) && ok;

    ID3D11DeviceContext_VSSetShader(ctx, vs, NULL, 0);
    ID3D11DeviceContext_DrawIndexed(ctx, 3, 0, 0);
    ok = expect_pixel("indexed draw with the vertex shader", ctx, target, staging, RED) && ok;

    puts(ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
