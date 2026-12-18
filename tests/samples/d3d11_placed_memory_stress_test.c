/*
 * 32-bit D3D11 test of the bookkeeping of DXMT's CPU-placed memory. A 32-bit process gets placed memory in runs of
 * 16 KB host pages taken from shared slabs (small allocations) or regions of their own (large ones); this creates and
 * releases dynamic vertex buffers of pseudo-random sizes (a fixed seed, from 1 byte to about 300 KB, so runs of 1 to 17
 * host pages) in an order that frees runs out of sequence and reuses them.
 *
 * Verdict, exits 0 when all hold: every buffer's memory starts on a host page; no two live buffers share a host page;
 * what a buffer was filled with is still there when it is read back after other buffers came and went (overlapping
 * runs corrupt each other); and once everything is released and the GPU is idle the address space falls back to within
 * RETURN_SLACK of where it was before.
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
#define MAX_BYTES (17 * HOST_PAGE) /* 17 pages: one more than a slab takes, so the largest ones get a region each */
#define SLOTS 96                   /* live buffers at most */
#define STEPS 1500                 /* creations and releases */
#define CHECK_EVERY 100            /* steps between a read-back of every live buffer and a wait for the GPU */
#define SEED 0x5eed1234u
#define RETURN_SLACK (4 << 20)     /* the slab DXMT keeps, heap growth and the GPU's last command buffers */

struct slot {
    ID3D11Buffer *buffer;
    uint8_t *address; /* where a Map gave the memory, NULL while the slot is empty */
    UINT bytes;
    uint32_t pattern;
};

static uint32_t rng_state = SEED;

static uint32_t next_random(void)
{
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 17;
    rng_state ^= rng_state << 5;
    return rng_state;
}

/* The byte of a buffer with this pattern at this offset. */
static uint8_t pattern_byte(uint32_t pattern, UINT offset)
{
    return (uint8_t)((pattern * 2654435761u) >> 24) ^ (uint8_t)(offset * 31u + (offset >> 8));
}

/* A size that is one byte, a few hundred bytes, or a run of 1 to 17 host pages ending anywhere in its last page. */
static UINT random_size(void)
{
    uint32_t r = next_random();
    if (r % 16 == 0) return 1 + (next_random() % 300);
    UINT pages = 1 + (next_random() % 17);
    return (pages - 1) * HOST_PAGE + 1 + (next_random() % HOST_PAGE);
}

/* Bytes of address space the process can no longer allocate: every 64 KB allocation granule that holds a reserved or
 * committed page (see d3d11_small_placed_memory_test.c). */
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

/* Maps the buffer without discarding it, which keeps its memory, and returns the address (NULL on failure). */
static uint8_t *map_buffer(ID3D11DeviceContext *ctx, ID3D11Buffer *buffer)
{
    D3D11_MAPPED_SUBRESOURCE m;
    if (FAILED(ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)buffer, 0, D3D11_MAP_WRITE_NO_OVERWRITE, 0, &m)))
        return NULL;
    return m.pData;
}

static int pages_overlap(const struct slot *a, const struct slot *b)
{
    uintptr_t a_first = (uintptr_t)a->address / HOST_PAGE, a_last = ((uintptr_t)a->address + a->bytes - 1) / HOST_PAGE;
    uintptr_t b_first = (uintptr_t)b->address / HOST_PAGE, b_last = ((uintptr_t)b->address + b->bytes - 1) / HOST_PAGE;
    return a_first <= b_last && b_first <= a_last;
}

static struct slot slots[SLOTS];
static int errors;

static void fail(const char *what, int index)
{
    if (errors++ < 10) printf("FAIL: %s (slot %d)\n", what, index);
}

/* Creates a buffer in a slot, fills it with its pattern and checks where its memory is. */
static int create(ID3D11Device *dev, ID3D11DeviceContext *ctx, int index)
{
    struct slot *s = &slots[index];
    D3D11_BUFFER_DESC bd = {0};
    bd.ByteWidth = random_size();
    bd.Usage = D3D11_USAGE_DYNAMIC;
    bd.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    bd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    if (FAILED(ID3D11Device_CreateBuffer(dev, &bd, NULL, &s->buffer))) {
        printf("CreateBuffer of %u bytes failed\n", (unsigned)bd.ByteWidth);
        return 0;
    }
    s->bytes = bd.ByteWidth;
    s->pattern = next_random();
    s->address = map_buffer(ctx, s->buffer);
    if (!s->address) { puts("Map failed"); return 0; }
    for (UINT i = 0; i < s->bytes; i++) s->address[i] = pattern_byte(s->pattern, i);
    ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)s->buffer, 0);
    if ((uintptr_t)s->address & (HOST_PAGE - 1)) fail("memory does not start on a host page", index);
    for (int j = 0; j < SLOTS; j++)
        if (j != index && slots[j].address && pages_overlap(s, &slots[j])) fail("two buffers share a host page", index);
    return 1;
}

/* Reads back what a slot's buffer was filled with. */
static int verify(ID3D11DeviceContext *ctx, int index)
{
    struct slot *s = &slots[index];
    uint8_t *again = map_buffer(ctx, s->buffer);
    if (!again) return 0;
    if (again != s->address) fail("the memory of a buffer moved", index);
    for (UINT i = 0; i < s->bytes; i++) {
        if (again[i] != pattern_byte(s->pattern, i)) {
            fail("a buffer's contents changed", index);
            break;
        }
    }
    ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)s->buffer, 0);
    return 1;
}

static void release(int index)
{
    ID3D11Buffer_Release(slots[index].buffer);
    memset(&slots[index], 0, sizeof(slots[index]));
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
    if (!wait_idle(dev, ctx)) { puts("the GPU did not finish"); return 1; }
    SIZE_T before = used_address_space();

    int created = 0, released = 0, peak = 0, live = 0;
    for (int step = 1; step <= STEPS; step++) {
        int index = (int)(next_random() % SLOTS);
        if (slots[index].buffer) {
            if (!verify(ctx, index)) { puts("Map failed"); return 1; }
            release(index);
            released++;
            live--;
        } else {
            if (!create(dev, ctx, index)) return 1;
            created++;
            if (++live > peak) peak = live;
        }
        if (step % CHECK_EVERY == 0) {
            for (int i = 0; i < SLOTS; i++)
                if (slots[i].buffer && !verify(ctx, i)) { puts("Map failed"); return 1; }
            if (!wait_idle(dev, ctx)) { puts("the GPU did not finish"); return 1; }
        }
    }
    SIZE_T peak_used = used_address_space();
    for (int i = 0; i < SLOTS; i++) {
        if (!slots[i].buffer) continue;
        if (!verify(ctx, i)) { puts("Map failed"); return 1; }
        release(i);
        released++;
    }
    if (!wait_idle(dev, ctx)) { puts("the GPU did not finish"); return 1; }
    SIZE_T after = used_address_space();

    printf("%d buffers created, %d released, at most %d live; address space %.1f MB before, %.1f MB at the end of the "
           "run, %.1f MB after releasing everything\n",
           created, released, peak, before / 1048576.0, peak_used / 1048576.0, after / 1048576.0);
    if (errors) printf("%d problems\n", errors);
    if (after > before + RETURN_SLACK) {
        puts("FAIL: the memory of released buffers did not go back");
        errors++;
    }
    return errors != 0;
}
