/*
 * 32-bit D3D11 test of DXMT's argument buffer ring. DXMT encodes the vertex buffers and shader resources of every draw
 * call into argument buffers that the GPU reads; a 32-bit process cannot address Metal's own allocations, so the
 * blocks of that ring are memory DXMT allocates itself and Metal wraps without a copy ("placed" memory), like the
 * memory of dynamic buffers (see d3d11_placed_memory_test.c). The ring grows by a block whenever the draws of the
 * frames in flight need more room. This program is linked without NX_COMPAT, as many games are, so Wine maps every
 * page of the process executable, and under Rosetta the first store of DXMT's encoder thread into an executable page
 * of a block the GPU is about to use stalls for about a second.
 *
 * The encoder runs on a thread of its own, so the stall shows as the time the program waits for the GPU, not as CPU
 * time of the calling thread. A first frame is not timed: DXMT builds its render pipeline on it, which takes longer
 * than STALL_MS on a cold cache and is not the stall. Verdict: no later frame (its draws, the flush and the wait for
 * the GPU to finish) takes longer than STALL_MS. Exits 0 when none does.
 */
#define COBJMACROS
#include <d3d11.h>
#include <d3dcompiler.h>
#include <stdio.h>
#include <string.h>
#include <windows.h>

#define FRAMES 12
#define DRAWS_PER_FRAME 20000 /* enough argument data per frame (4 MB a block) to take new blocks of the ring */
#define STALL_MS 250.0        /* a quarter of the stall; a frame of simple draws takes far less */

static const char shader[] =
    "Texture2D tex : register(t0);\n"
    "float4 vs(float2 pos : POSITION, float2 offset : TEXCOORD) : SV_Position { return float4(pos + offset, 0, 1); }\n"
    "float4 ps(float4 pos : SV_Position) : SV_Target { return tex.Load(int3(0, 0, 0)); }\n";

typedef HRESULT(WINAPI *compile_fn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *, ID3DInclude *,
                                    const char *, const char *, UINT, UINT, ID3DBlob **, ID3DBlob **);

static double now_ms(void)
{
    LARGE_INTEGER freq, t;
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&t);
    return (double)t.QuadPart * 1000.0 / (double)freq.QuadPart;
}

static ID3DBlob *compile(compile_fn fn, const char *entry, const char *target)
{
    ID3DBlob *code = NULL, *errors = NULL;
    if (FAILED(fn(shader, sizeof(shader) - 1, NULL, NULL, NULL, entry, target, 0, 0, &code, &errors))) {
        if (errors) puts((const char *)ID3D10Blob_GetBufferPointer(errors));
        return NULL;
    }
    return code;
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
        {"TEXCOORD", 0, DXGI_FORMAT_R32G32_FLOAT, 1, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
    };
    if (FAILED(ID3D11Device_CreateVertexShader(dev, ID3D10Blob_GetBufferPointer(vs_code), ID3D10Blob_GetBufferSize(vs_code), NULL, &vs)) ||
        FAILED(ID3D11Device_CreatePixelShader(dev, ID3D10Blob_GetBufferPointer(ps_code), ID3D10Blob_GetBufferSize(ps_code), NULL, &ps)) ||
        FAILED(ID3D11Device_CreateInputLayout(dev, elements, 2, ID3D10Blob_GetBufferPointer(vs_code), ID3D10Blob_GetBufferSize(vs_code), &layout))) {
        puts("shader or layout creation failed");
        return 1;
    }

    D3D11_TEXTURE2D_DESC td = {0};
    td.Width = td.Height = 64; td.MipLevels = td.ArraySize = 1;
    td.Format = DXGI_FORMAT_R8G8B8A8_UNORM; td.SampleDesc.Count = 1;
    td.Usage = D3D11_USAGE_DEFAULT; td.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
    ID3D11Texture2D *rt = NULL, *other = NULL, *staging = NULL;
    ID3D11RenderTargetView *rtv = NULL;
    ID3D11ShaderResourceView *srv[2] = {NULL, NULL};
    if (FAILED(ID3D11Device_CreateTexture2D(dev, &td, NULL, &rt)) || FAILED(ID3D11Device_CreateTexture2D(dev, &td, NULL, &other)) ||
        FAILED(ID3D11Device_CreateRenderTargetView(dev, (ID3D11Resource *)rt, NULL, &rtv)) ||
        FAILED(ID3D11Device_CreateShaderResourceView(dev, (ID3D11Resource *)rt, NULL, &srv[0])) ||
        FAILED(ID3D11Device_CreateShaderResourceView(dev, (ID3D11Resource *)other, NULL, &srv[1]))) {
        puts("texture creation failed");
        return 1;
    }
    td.Usage = D3D11_USAGE_STAGING; td.BindFlags = 0; td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    if (FAILED(ID3D11Device_CreateTexture2D(dev, &td, NULL, &staging))) { puts("staging creation failed"); return 1; }

    /* Two vertex buffers per slot: alternating them makes every draw change the vertex buffers and the shader resource,
     * so DXMT encodes new argument buffer contents for each. */
    const float triangle[6] = {0.f, 0.f, 0.f, 0.f, 0.f, 0.f};
    D3D11_BUFFER_DESC bd = {0};
    bd.ByteWidth = sizeof(triangle); bd.Usage = D3D11_USAGE_DEFAULT; bd.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    D3D11_SUBRESOURCE_DATA init = {triangle, 0, 0};
    ID3D11Buffer *vb[2][2];
    for (int slot = 0; slot < 2; slot++)
        for (int i = 0; i < 2; i++)
            if (FAILED(ID3D11Device_CreateBuffer(dev, &bd, &init, &vb[slot][i]))) { puts("CreateBuffer failed"); return 1; }

    D3D11_VIEWPORT vp = {0, 0, 64, 64, 0, 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, &vp);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, &rtv, NULL);
    ID3D11DeviceContext_IASetInputLayout(ctx, layout);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ID3D11DeviceContext_VSSetShader(ctx, vs, NULL, 0);
    ID3D11DeviceContext_PSSetShader(ctx, ps, NULL, 0);

    double worst = 0;
    const UINT stride = 8, offset = 0;
    for (int frame = -1; frame < FRAMES; frame++) { /* frame -1 warms up the pipeline and is not part of the verdict */
        double t0 = now_ms();
        for (int i = 0; i < DRAWS_PER_FRAME; i++) {
            ID3D11Buffer *buffers[2] = {vb[0][i & 1], vb[1][i & 1]};
            const UINT strides[2] = {stride, stride}, offsets[2] = {offset, offset};
            ID3D11DeviceContext_IASetVertexBuffers(ctx, 0, 2, buffers, strides, offsets);
            ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, &srv[i & 1]);
            ID3D11DeviceContext_Draw(ctx, 3, 0);
        }
        ID3D11DeviceContext_CopyResource(ctx, (ID3D11Resource *)staging, (ID3D11Resource *)rt);
        D3D11_MAPPED_SUBRESOURCE m;
        if (FAILED(ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)staging, 0, D3D11_MAP_READ, 0, &m))) { puts("Map failed"); return 1; }
        ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)staging, 0);
        double ms = now_ms() - t0;
        printf("%s %d: %.1f ms\n", frame < 0 ? "warm-up frame" : "frame", frame < 0 ? 0 : frame, ms);
        if (frame >= 0 && ms > worst) worst = ms;
    }
    printf("slowest frame of %d draws: %.1f ms (limit %.0f ms)\n", DRAWS_PER_FRAME, worst, STALL_MS);
    if (worst > STALL_MS) {
        puts("FAIL: a frame stalled");
        return 1;
    }
    return 0;
}
