// Gluon overlay GL fix.
//
// Valve's gameoverlayrenderer streams its vertex data with hundreds to thousands of tiny glBufferSubData
// calls per frame into one buffer (a ring that it orphans with glBufferData(NULL) when it wraps). On Apple's
// Metal-backed OpenGL each of those calls goes through GLDContextRec::flushResource -> flushContext and
// submits a Metal command buffer, so the per-frame cost grows without bound (a D3D9/wined3d game falls from
// ~100 to ~30 fps within about 80 s once the shim routes presents through the overlay).
//
// The overlay resolves its GL entry points with dlsym(). This library, appended to
// STEAM_DYLD_INSERT_LIBRARIES, rebinds the overlay's dlsym import so that glBufferSubData is replaced by
// glMapBufferRange(WRITE | UNSYNCHRONIZED) + memcpy + glUnmapBuffer, which does not force a flush. The ring
// guarantees that a written range is not in flight again before the overlay orphans the buffer.
// Any failure falls back to the real glBufferSubData. GLUON_OVERLAY_GLFIX=0 disables the hook.
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

typedef void (*sub_fn)(unsigned, long, long, const void *);
typedef void *(*map_fn)(unsigned, long, long, unsigned);
typedef unsigned char (*unmap_fn)(unsigned);
static sub_fn real_sub;
static map_fn map_range;
static unmap_fn unmap_buffer;

#define GL_MAP_WRITE_BIT 0x0002
#define GL_MAP_UNSYNCHRONIZED_BIT 0x0020

static void glfix_sub_data(unsigned target, long offset, long size, const void *data)
{
    if (map_range && unmap_buffer && size > 0 && data) {
        void *p = map_range(target, offset, size, GL_MAP_WRITE_BIT | GL_MAP_UNSYNCHRONIZED_BIT);
        if (p) {
            memcpy(p, data, (size_t)size);
            if (unmap_buffer(target)) return;
        }
    }
    real_sub(target, offset, size, data);
}

static void *glfix_dlsym(void *handle, const char *name)
{
    void *r = dlsym(handle, name);
    if (r && name && !strcmp(name, "glBufferSubData")) {
        if (!real_sub) {
            real_sub = (sub_fn)r;
            map_range = (map_fn)dlsym(handle, "glMapBufferRange");
            unmap_buffer = (unmap_fn)dlsym(handle, "glUnmapBuffer");
        }
        return (void *)glfix_sub_data;
    }
    return r;
}

static void rebind_dlsym(const struct mach_header_64 *mh, intptr_t slide)
{
    const struct load_command *lc = (const void *)(mh + 1);
    const struct symtab_command *st = NULL;
    const struct dysymtab_command *dst = NULL;
    const struct segment_command_64 *link = NULL;
    for (uint32_t i = 0; i < mh->ncmds; i++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
        if (lc->cmd == LC_SYMTAB) st = (const void *)lc;
        else if (lc->cmd == LC_DYSYMTAB) dst = (const void *)lc;
        else if (lc->cmd == LC_SEGMENT_64 && !strcmp(((const struct segment_command_64 *)lc)->segname, "__LINKEDIT"))
            link = (const void *)lc;
    }
    if (!st || !dst || !link) return;
    uintptr_t base = slide + link->vmaddr - link->fileoff;
    const struct nlist_64 *syms = (const void *)(base + st->symoff);
    const char *strs = (const char *)(base + st->stroff);
    const uint32_t *ind = (const void *)(base + dst->indirectsymoff);
    lc = (const void *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
        if (lc->cmd != LC_SEGMENT_64) continue;
        const struct segment_command_64 *sg = (const void *)lc;
        const struct section_64 *sec = (const void *)(sg + 1);
        for (uint32_t j = 0; j < sg->nsects; j++, sec++) {
            uint32_t t = sec->flags & SECTION_TYPE;
            if (t != S_LAZY_SYMBOL_POINTERS && t != S_NON_LAZY_SYMBOL_POINTERS) continue;
            void **p = (void **)(slide + sec->addr);
            for (uint32_t k = 0; k < sec->size / sizeof(void *); k++) {
                uint32_t si = ind[sec->reserved1 + k];
                if (si == INDIRECT_SYMBOL_LOCAL || si == INDIRECT_SYMBOL_ABS) continue;
                if (strcmp(strs + syms[si].n_un.n_strx, "_dlsym")) continue;
                long pg = getpagesize();
                mprotect((void *)((uintptr_t)&p[k] & ~(uintptr_t)(pg - 1)), pg, PROT_READ | PROT_WRITE);
                p[k] = (void *)glfix_dlsym;
            }
        }
    }
}

static void on_image(const struct mach_header *mh, intptr_t slide)
{
    Dl_info di;
    if (dladdr(mh, &di) && di.dli_fname && strstr(di.dli_fname, "gameoverlayrenderer"))
        rebind_dlsym((const struct mach_header_64 *)mh, slide);
}

__attribute__((constructor)) static void glfix_init(void)
{
    const char *off = getenv("GLUON_OVERLAY_GLFIX");
    if (off && !strcmp(off, "0")) return;
    _dyld_register_func_for_add_image(on_image);
}
