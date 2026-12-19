/*
 * 32-bit D3D11 test of the address space DXMT's CPU-placed memory takes for small buffers. A 32-bit process has 2 GB of
 * it, and DXMT gives every dynamic buffer placed memory in host pages of its own: a 4 KB vertex buffer must cost one
 * 16 KB host page, shared with other placed memory, not a 64 KB allocation granule of its own. The memory of released
 * buffers must go back to the allocator.
 *
 * Verdict: creating BUFFERS dynamic vertex buffers of 4 KB takes at most LIMIT_PER_BUFFER bytes of address space per
 * buffer (counted in allocation granules), each one's memory starts on a host page, and once they are released and the
 * GPU is idle the address space falls back to within RETURN_SLACK of where it was before. Exits 0 when all three hold.
 */
#define COBJMACROS
#include <d3d11.h>
#include <stdint.h>
#include <stdio.h>
#include <windows.h>

#define HOST_PAGE 16384
#define GRANULE 65536
#define BUFFER_BYTES 4096
#define BUFFERS 1024
#define LIMIT_PER_BUFFER (2 * HOST_PAGE) /* one host page plus DXMT's own objects; a region each takes a granule */
#define RETURN_SLACK (4 << 20) /* the slab DXMT keeps, heap growth and the GPU's last command buffers */

/* Bytes of address space the process can no longer allocate: every 64 KB allocation granule that holds a reserved or
 * committed page. VirtualAlloc places a new region on a granule boundary, so the rest of a granule a small region
 * starts is lost to other regions too. */
static SIZE_T used_address_space(void)
{
    MEMORY_BASIC_INFORMATION info;
    uintptr_t next_granule = 0, used = 0;
    char *p = NULL;
    while (VirtualQuery(p, &info, sizeof(info)) == sizeof(info)) {
        uintptr_t start = (uintptr_t)info.BaseAddress, end = start + info.RegionSize;
        if (info.State != MEM_FREE) {
            uintptr_t first = start & ~(uintptr_t)(GRANULE - 1);
            if (first < next_granule) first = next_granule;
            next_granule = (end + GRANULE - 1) & ~(uintptr_t)(GRANULE - 1);
            if (next_granule > first) used += next_granule - first;
        }
        if (end <= (uintptr_t)p) break;
        p = (char *)end;
    }
    return used;
}

/* Waits until the GPU has finished everything submitted so far, so DXMT frees what released buffers held. */
static int wait_idle(ID3D11Device *dev, ID3D11DeviceContext *ctx)
{
    D3D11_QUERY_DESC qd = {D3D11_QUERY_EVENT, 0};
    ID3D11Query *q = NULL;
    BOOL done = FALSE;
    if (FAILED(ID3D11Device_CreateQuery(dev, &qd, &q))) return 0;
    ID3D11DeviceContext_End(ctx, (ID3D11Asynchronous *)q);
    ID3D11DeviceContext_Flush(ctx);
    for (int i = 0; i < 2000; i++) {
        if (ID3D11DeviceContext_GetData(ctx, (ID3D11Asynchronous *)q, &done, sizeof(done), 0) == S_OK) break;
        Sleep(1);
    }
    ID3D11Query_Release(q);
    return done;
}

int main(void)
{
    ID3D11Device *dev = NULL;
    ID3D11DeviceContext *ctx = NULL;
    D3D_FEATURE_LEVEL fl;
    if (FAILED(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &dev, &fl,
                                 &ctx))) {
        puts("D3D11CreateDevice failed");
        return 1;
    }

    D3D11_BUFFER_DESC bd = {0};
    bd.ByteWidth = BUFFER_BYTES;
    bd.Usage = D3D11_USAGE_DYNAMIC;
    bd.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    bd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;

    if (!wait_idle(dev, ctx)) { puts("the GPU did not finish"); return 1; }
    SIZE_T before = used_address_space();
    int unaligned = 0;
    static ID3D11Buffer *buffers[BUFFERS];
    for (int i = 0; i < BUFFERS; i++) {
        D3D11_MAPPED_SUBRESOURCE m;
        if (FAILED(ID3D11Device_CreateBuffer(dev, &bd, NULL, &buffers[i]))) { puts("CreateBuffer failed"); return 1; }
        /* No discard: it would give the buffer new memory and keep the old until the GPU is done with it. */
        HRESULT hr = ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)buffers[i], 0, D3D11_MAP_WRITE_NO_OVERWRITE, 0, &m);
        if (FAILED(hr)) { puts("Map failed"); return 1; }
        if ((uintptr_t)m.pData & (HOST_PAGE - 1)) unaligned++;
        ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)buffers[i], 0);
    }
    SIZE_T created = used_address_space();
    for (int i = 0; i < BUFFERS; i++) ID3D11Buffer_Release(buffers[i]);
    if (!wait_idle(dev, ctx)) { puts("the GPU did not finish"); return 1; }
    SIZE_T released = used_address_space();

    double per_buffer = created > before ? (double)(created - before) / BUFFERS : 0;
    printf("address space: %.1f MB before, %.1f MB with %d buffers of %d bytes (%.0f bytes each, limit %d), "
           "%.1f MB after releasing them\n",
           before / 1048576.0, created / 1048576.0, BUFFERS, BUFFER_BYTES, per_buffer, LIMIT_PER_BUFFER,
           released / 1048576.0);
    int failed = 0;
    if (unaligned) {
        printf("FAIL: %d of %d buffers do not start on a %d byte host page\n", unaligned, BUFFERS, HOST_PAGE);
        failed = 1;
    }
    if (per_buffer > LIMIT_PER_BUFFER) {
        puts("FAIL: small buffers take more address space than a host page each");
        failed = 1;
    }
    if (released > before + RETURN_SLACK) {
        puts("FAIL: the memory of released buffers did not go back");
        failed = 1;
    }
    return failed;
}
