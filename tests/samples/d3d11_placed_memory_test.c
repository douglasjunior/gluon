/*
 * 32-bit D3D11 test of DXMT's CPU-placed buffer memory. A 32-bit process cannot address Metal's own allocations, so
 * DXMT keeps the memory of dynamic buffers itself and Metal wraps it without a copy. Wine maps every page of a
 * process that has a module without NX_COMPAT executable (this program is linked without it, as many games are), and
 * under Rosetta a store to an executable page that shares a host page with memory the GPU has used stalls the process
 * for about a second.
 *
 * Verdict: no first CPU store to a new dynamic buffer, made after the GPU has read it, takes more than STALL_MS of
 * CPU time (the stall is the time spent retrying the fault, so it counts as CPU time of the storing thread, while
 * being preempted does not). Exits 0 when none does. Where the memory starts is printed but is not part of the verdict
 * here, because a stall is what breaks games; d3d11_small_placed_memory_test.c checks the alignment.
 *
 * Built twice. By default the program itself lacks NX_COMPAT, so Wine makes every page executable from the start. With
 * LATE_LOAD the program has NX_COMPAT and loads nx_incompatible_module.dll (which lacks it) only after the buffers
 * were created and used by the GPU: Wine then adds the execute permission to every existing allocation at once, the
 * way a game does that loads a legacy DLL (a video or input library) late.
 */
#define COBJMACROS
#include <d3d11.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <windows.h>

#define HOST_PAGE 16384
#define BUFFER_BYTES (1 << 20) /* small buffers do not stall under stock DXMT; ones of a game's size do */
#define BUFFERS 64
#define STALL_MS 250.0 /* a quarter of the stall; a store takes microseconds */

/* CPU time of the calling thread in milliseconds. */
static double cpu_ms(void)
{
    FILETIME created, exited, kernel, user;
    GetThreadTimes(GetCurrentThread(), &created, &exited, &kernel, &user);
    return (double)(((ULONGLONG)kernel.dwHighDateTime << 32 | kernel.dwLowDateTime) +
                    ((ULONGLONG)user.dwHighDateTime << 32 | user.dwLowDateTime)) / 10000.0;
}

/* Maps the buffer, stores into it if `fill` is not negative and returns the CPU time the stores took; *where gets the
 * address. */
static double map_store(ID3D11DeviceContext *ctx, ID3D11Buffer *buf, D3D11_MAP type, int fill, void **where)
{
    D3D11_MAPPED_SUBRESOURCE m;
    double t0, t1 = 0;
    if (FAILED(ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)buf, 0, type, 0, &m))) return -1;
    t0 = cpu_ms();
    if (fill >= 0) memset(m.pData, fill, BUFFER_BYTES);
    t1 = cpu_ms();
    if (where) *where = m.pData;
    ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)buf, 0);
    return t1 - t0;
}

int main(void)
{
    ID3D11Device *dev = NULL;
    ID3D11DeviceContext *ctx = NULL;
    D3D_FEATURE_LEVEL fl;
    if (FAILED(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &dev, &fl, &ctx))) {
        puts("D3D11CreateDevice failed");
        return 1;
    }

    D3D11_BUFFER_DESC bd = {0};
    bd.ByteWidth = BUFFER_BYTES;
    bd.Usage = D3D11_USAGE_DYNAMIC;
    bd.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    bd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    D3D11_BUFFER_DESC dd = {0};
    dd.ByteWidth = BUFFER_BYTES;
    dd.Usage = D3D11_USAGE_DEFAULT;
    dd.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    ID3D11Buffer *dst = NULL;
    if (FAILED(ID3D11Device_CreateBuffer(dev, &dd, NULL, &dst))) { puts("CreateBuffer (default) failed"); return 1; }

    /* Each new dynamic buffer is mapped without a store, read by the GPU (a copy), and only then stored to: the
     * first touch of its pages comes after the GPU has used them. */
    int unaligned = 0;
    double worst = 0;
    ID3D11Buffer *buffers[BUFFERS];
    for (int i = 0; i < BUFFERS; i++) {
        void *p = NULL;
        if (FAILED(ID3D11Device_CreateBuffer(dev, &bd, NULL, &buffers[i]))) { puts("CreateBuffer failed"); return 1; }
        if (map_store(ctx, buffers[i], D3D11_MAP_WRITE_DISCARD, -1, &p) < 0) { puts("Map failed"); return 1; }
        if ((uintptr_t)p & (HOST_PAGE - 1)) unaligned++;
        ID3D11DeviceContext_CopyResource(ctx, (ID3D11Resource *)dst, (ID3D11Resource *)buffers[i]);
        ID3D11DeviceContext_Flush(ctx);
#ifndef LATE_LOAD
        double ms = map_store(ctx, buffers[i], D3D11_MAP_WRITE_NO_OVERWRITE, i, NULL);
        if (ms < 0) { puts("Map failed"); return 1; }
        if (ms > worst) worst = ms;
#endif
    }
#ifdef LATE_LOAD
    if (!LoadLibraryA("nx_incompatible_module.dll")) { puts("LoadLibrary failed"); return 1; }
    for (int i = 0; i < BUFFERS; i++) {
        double ms = map_store(ctx, buffers[i], D3D11_MAP_WRITE_NO_OVERWRITE, i, NULL);
        if (ms < 0) { puts("Map failed"); return 1; }
        if (ms > worst) worst = ms;
    }
#endif
    printf("diagnostic: %d of %d dynamic buffers not on a %d byte boundary\n", unaligned, BUFFERS, HOST_PAGE);
    printf("slowest first store into a dynamic buffer: %.3f ms of CPU time (limit %.0f ms)\n", worst, STALL_MS);
    if (worst > STALL_MS) {
        puts("FAIL: a store stalled");
        return 1;
    }
    return 0;
}
