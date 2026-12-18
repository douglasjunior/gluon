/*
 * 32-bit D3D11 test of DXMT's CPU-placed memory in a fragmented address space. Small placed allocations come from 1 MB
 * slabs; when the process has no free 1 MB range left to take a slab from, a small allocation must still succeed
 * wherever its run of host pages fits, as a region of its own, instead of failing a buffer creation because of an
 * address space that has holes.
 *
 * The program reserves the whole address space in 64 KB allocation granules and releases all but every 16th, so that
 * the largest free range is 960 KB and no slab fits. It then creates BUFFERS dynamic vertex buffers of 4 KB to 36 KB,
 * more than the free pages of the slabs DXMT already holds can serve.
 *
 * Verdict, exits 0 when all hold: no range of 1 MB can be reserved (the setup worked); every creation and Map
 * succeeds; each buffer's memory starts on a host page, holds what it was filled with and shares no host page with
 * another buffer; and once the buffers are released and the GPU is idle, the free granules of the address space are
 * back to within GRANULE_SLACK of the count before (the regions that small allocations fell back to are freed).
 */
#define COBJMACROS
#include <d3d11.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>

#define HOST_PAGE 16384
#define GRANULE 65536
#define SLAB 1048576
#define BUFFERS 256
#define MAX_GRANULES 65536 /* 4 GB */
#define KEPT_EVERY (SLAB / GRANULE) /* 16: free ranges of 15 granules, 960 KB */
#define GRANULE_SLACK 8 /* the heap and DXMT's objects may keep a few granules; a leaked region is one per buffer */

static void *granules[MAX_GRANULES];
static void *probe[MAX_GRANULES];

static int compare_addresses(const void *a, const void *b)
{
    void *x = *(void *const *)a, *y = *(void *const *)b;
    return x < y ? -1 : x > y;
}

/* Whether a range of the size of a slab can still be reserved. (VirtualQuery also reports free ranges that Wine keeps
 * out of reach of VirtualAlloc, so it does not tell.) */
static int slab_fits(void)
{
    void *p = VirtualAlloc(NULL, SLAB, MEM_RESERVE, PAGE_NOACCESS);
    if (p) VirtualFree(p, 0, MEM_RELEASE);
    return p != NULL;
}

/* Waits until the GPU has finished everything submitted so far. */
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

/* Reserves every free granule of the address space; returns how many. */
static int reserve_everything(void)
{
    int count = 0;
    while (count < MAX_GRANULES && (granules[count] = VirtualAlloc(NULL, GRANULE, MEM_RESERVE, PAGE_NOACCESS))) count++;
    return count;
}

/* Keeps every KEPT_EVERY-th granule by address and releases the rest: the free ranges are KEPT_EVERY - 1 granules long,
 * the most that stays under a slab, so the process still finds room for what is not a slab (its heap grows in blocks
 * of hundreds of KB). */
static void punch_holes(int count)
{
    qsort(granules, count, sizeof(granules[0]), compare_addresses);
    for (int i = 0; i < count; i++) {
        if (i % KEPT_EVERY == KEPT_EVERY - 1) continue;
        VirtualFree(granules[i], 0, MEM_RELEASE);
        granules[i] = NULL;
    }
}

/* How many granules of the address space are free now: reserves them all, counts, and releases them again. */
static int count_free_granules(void)
{
    int count = 0;
    while (count < MAX_GRANULES && (probe[count] = VirtualAlloc(NULL, GRANULE, MEM_RESERVE, PAGE_NOACCESS))) count++;
    for (int i = 0; i < count; i++) VirtualFree(probe[i], 0, MEM_RELEASE);
    return count;
}

static void release_reservations(int count)
{
    for (int i = 0; i < count; i++)
        if (granules[i]) VirtualFree(granules[i], 0, MEM_RELEASE);
}

struct slot {
    ID3D11Buffer *buffer;
    uint8_t *address;
    UINT bytes;
};

static struct slot slots[BUFFERS];

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    ID3D11Device *dev = NULL;
    ID3D11DeviceContext *ctx = NULL;
    D3D_FEATURE_LEVEL fl;
    if (FAILED(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &dev, &fl,
                                 &ctx))) {
        puts("D3D11CreateDevice failed");
        return 1;
    }
    if (!wait_idle(dev, ctx)) { puts("the GPU did not finish"); return 1; }

    int reserved = reserve_everything();
    punch_holes(reserved);
    printf("%d granules of address space reserved, all but every %dth released\n", reserved, KEPT_EVERY);
    if (slab_fits()) {
        puts("FAIL: the address space is not fragmented enough to test anything");
        return 1;
    }

    int free_before = count_free_granules();
    int failures = 0, first_failure = -1;
    D3D11_BUFFER_DESC bd = {0};
    bd.Usage = D3D11_USAGE_DYNAMIC;
    bd.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    bd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    for (int i = 0; i < BUFFERS; i++) {
        D3D11_MAPPED_SUBRESOURCE m;
        bd.ByteWidth = 4096 + (i % 9) * 4096;
        HRESULT created = ID3D11Device_CreateBuffer(dev, &bd, NULL, &slots[i].buffer);
        if (FAILED(created)) {
            if (!failures) printf("CreateBuffer of %u bytes failed: %08x\n", (unsigned)bd.ByteWidth, (unsigned)created);
            if (!failures++) first_failure = i;
            slots[i].buffer = NULL;
            continue;
        }
        HRESULT mapped = ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)slots[i].buffer, 0,
                                                 D3D11_MAP_WRITE_NO_OVERWRITE, 0, &m);
        if (FAILED(mapped) || !m.pData) {
            if (!failures) printf("Map of buffer %d failed: %08x\n", i, (unsigned)mapped);
            if (!failures++) first_failure = i;
            continue;
        }
        slots[i].address = m.pData;
        slots[i].bytes = bd.ByteWidth;
        memset(m.pData, i, bd.ByteWidth);
        ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)slots[i].buffer, 0);
    }

    int unaligned = 0, corrupted = 0, shared = 0;
    for (int i = 0; i < BUFFERS; i++) {
        struct slot *s = &slots[i];
        if (!s->address) continue;
        if ((uintptr_t)s->address & (HOST_PAGE - 1)) unaligned++;
        for (UINT b = 0; b < s->bytes; b++) {
            if (s->address[b] != (uint8_t)i) { corrupted++; break; }
        }
        for (int j = i + 1; j < BUFFERS; j++) {
            struct slot *t = &slots[j];
            if (!t->address) continue;
            uintptr_t s_last = ((uintptr_t)s->address + s->bytes - 1) / HOST_PAGE;
            uintptr_t t_last = ((uintptr_t)t->address + t->bytes - 1) / HOST_PAGE;
            if ((uintptr_t)s->address / HOST_PAGE <= t_last && (uintptr_t)t->address / HOST_PAGE <= s_last) shared++;
        }
    }
    int slab_fit_after = slab_fits();
    for (int i = 0; i < BUFFERS; i++)
        if (slots[i].buffer) ID3D11Buffer_Release(slots[i].buffer);
    wait_idle(dev, ctx);
    int free_after = count_free_granules();
    release_reservations(reserved);

    printf("%d buffers created in the fragmented address space (a slab %s at the end)\n", BUFFERS - failures,
           slab_fit_after ? "fits" : "does not fit");
    printf("free granules: %d before, %d after the buffers were released\n", free_before, free_after);
    int failed = 0;
    if (failures) {
        printf("FAIL: %d of %d buffers could not be created or mapped, the first one is number %d\n", failures, BUFFERS,
               first_failure);
        failed = 1;
    }
    if (unaligned) {
        printf("FAIL: %d buffers do not start on a %d byte host page\n", unaligned, HOST_PAGE);
        failed = 1;
    }
    if (corrupted || shared) {
        printf("FAIL: %d buffers changed contents, %d pairs share a host page\n", corrupted, shared);
        failed = 1;
    }
    if (free_after < free_before - GRANULE_SLACK) {
        printf("FAIL: %d granules of address space were not given back\n", free_before - free_after);
        failed = 1;
    }
    return failed;
}
