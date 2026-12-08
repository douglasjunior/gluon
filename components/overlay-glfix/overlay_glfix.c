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
#include "macho_rebind.h"

#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <stdlib.h>
#include <string.h>

typedef void (*sub_fn)(unsigned, long, long, const void *);
typedef void *(*map_fn)(unsigned, long, long, unsigned);
typedef unsigned char (*unmap_fn)(unsigned);
static sub_fn real_sub;
static map_fn map_range;
static unmap_fn unmap_buffer;

#define GL_MAP_WRITE_BIT          0x0002
#define GL_MAP_UNSYNCHRONIZED_BIT 0x0020

static void glfix_sub_data(unsigned target, long offset, long size, const void *data) {
    if (map_range && unmap_buffer && size > 0 && data) {
        void *p = map_range(target, offset, size, GL_MAP_WRITE_BIT | GL_MAP_UNSYNCHRONIZED_BIT);
        if (p) {
            memcpy(p, data, (size_t)size);
            if (unmap_buffer(target)) return;
        }
    }
    real_sub(target, offset, size, data);
}

static void *glfix_dlsym(void *handle, const char *name) {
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

static void on_image(const struct mach_header *mh, intptr_t slide) {
    Dl_info di;
    if (dladdr(mh, &di) && di.dli_fname && strstr(di.dli_fname, "gameoverlayrenderer")) {
        const GluonRebinding dlsym_rebinding = {"dlsym", (const void *)glfix_dlsym};
        gluon_macho_rebind((const struct mach_header_64 *)mh, slide, &dlsym_rebinding, 1);
    }
}

__attribute__((constructor)) static void glfix_init(void) {
    const char *off = getenv("GLUON_OVERLAY_GLFIX");
    if (off && !strcmp(off, "0")) return;
    _dyld_register_func_for_add_image(on_image);
}
