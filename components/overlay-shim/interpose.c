#include "interpose.h"
#include "overlay_log.h"

#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#define MAX_INTERPOSE_ENTRIES 64

typedef struct {
    const void *replacement;
    const void *replacee;
} interpose_pair_t;

typedef struct {
    const char *symbol_name;
    void *replacement;
} resolved_interpose_t;

static resolved_interpose_t g_entries[MAX_INTERPOSE_ENTRIES];
static size_t g_entry_count = 0;
static void *g_cgl_flush_drawable = NULL;
static bool g_callback_registered = false;

static bool is_excluded_image(const char *path)
{
    if (path == NULL) {
        return true;
    }
    if (strncmp(path, "/System/Library/", 16) == 0 || strncmp(path, "/usr/lib/", 9) == 0) {
        return true;
    }
    if (strstr(path, "gameoverlayrenderer") != NULL || strstr(path, "libgluon_overlay_shim") != NULL) {
        return true;
    }
    return false;
}

static const void *lookup_replacement(const char *sym_name)
{
    if (sym_name == NULL || sym_name[0] != '_') {
        return NULL;
    }
    const char *unprefixed = sym_name + 1;
    for (size_t i = 0; i < g_entry_count; i++) {
        if (strcmp(unprefixed, g_entries[i].symbol_name) == 0) {
            return g_entries[i].replacement;
        }
    }
    return NULL;
}

static void rebind_image(const struct mach_header_64 *mh, intptr_t slide)
{
    if (mh == NULL || mh->magic != MH_MAGIC_64) {
        return;
    }

    const struct load_command *lc = (const void *)(mh + 1);
    const struct symtab_command *st = NULL;
    const struct dysymtab_command *dst = NULL;
    const struct segment_command_64 *link = NULL;

    for (uint32_t i = 0; i < mh->ncmds; i++) {
        if (lc->cmd == LC_SYMTAB) {
            st = (const void *)lc;
        } else if (lc->cmd == LC_DYSYMTAB) {
            dst = (const void *)lc;
        } else if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const void *)lc;
            if (strcmp(seg->segname, "__LINKEDIT") == 0) {
                link = seg;
            }
        }
        lc = (const void *)((const char *)lc + lc->cmdsize);
    }

    if (st == NULL || dst == NULL || link == NULL) {
        return;
    }

    uintptr_t link_base = (uintptr_t)slide + (uintptr_t)link->vmaddr - (uintptr_t)link->fileoff;
    const struct nlist_64 *syms = (const void *)(link_base + st->symoff);
    const char *strs = (const char *)(link_base + st->stroff);
    const uint32_t *ind = (const void *)(link_base + dst->indirectsymoff);
    long page_size = getpagesize();

    lc = (const void *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *sg = (const void *)lc;
            const struct section_64 *sec = (const void *)(sg + 1);
            for (uint32_t j = 0; j < sg->nsects; j++, sec++) {
                uint32_t sec_type = sec->flags & SECTION_TYPE;
                if (sec_type != S_LAZY_SYMBOL_POINTERS && sec_type != S_NON_LAZY_SYMBOL_POINTERS) {
                    continue;
                }
                void **ptrs = (void **)((uintptr_t)slide + (uintptr_t)sec->addr);
                uint32_t count = (uint32_t)(sec->size / sizeof(void *));
                for (uint32_t k = 0; k < count; k++) {
                    if ((uint64_t)sec->reserved1 + k >= dst->nindirectsyms) {
                        break;
                    }
                    uint32_t sym_idx = ind[sec->reserved1 + k];
                    if (sym_idx == INDIRECT_SYMBOL_LOCAL || sym_idx == INDIRECT_SYMBOL_ABS ||
                        sym_idx >= st->nsyms) {
                        continue;
                    }
                    uint32_t str_off = syms[sym_idx].n_un.n_strx;
                    if (str_off >= st->strsize) {
                        continue;
                    }
                    const void *replacement = lookup_replacement(strs + str_off);
                    if (replacement == NULL || ptrs[k] == replacement) {
                        continue;
                    }
                    void *page = (void *)((uintptr_t)&ptrs[k] & ~(uintptr_t)(page_size - 1));
                    if (mprotect(page, (size_t)page_size, PROT_READ | PROT_WRITE) == 0) {
                        ptrs[k] = (void *)replacement;
                    }
                }
            }
        }
        lc = (const void *)((const char *)lc + lc->cmdsize);
    }
}

static void on_image_added(const struct mach_header *mh, intptr_t slide)
{
    Dl_info di;
    if (dladdr(mh, &di) == 0 || is_excluded_image(di.dli_fname)) {
        return;
    }
    rebind_image((const struct mach_header_64 *)mh, slide);
}

static const struct mach_header_64 *find_overlay_header(void)
{
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name != NULL && strstr(name, "gameoverlayrenderer") != NULL) {
            return (const struct mach_header_64 *)_dyld_get_image_header(i);
        }
    }
    return NULL;
}

void gluon_overlay_apply_interposes(void)
{
    const struct mach_header_64 *overlay_mh = find_overlay_header();
    if (overlay_mh == NULL) {
        gluon_overlay_log("interpose: gameoverlayrenderer.dylib not loaded; skipping");
        return;
    }

    unsigned long sec_size = 0;
    const uint8_t *sec_data = getsectiondata(overlay_mh, "__DATA", "__interpose", &sec_size);
    if (sec_data == NULL) {
        sec_data = getsectiondata(overlay_mh, "__DATA_CONST", "__interpose", &sec_size);
    }
    if (sec_data == NULL || sec_size < sizeof(interpose_pair_t)) {
        gluon_overlay_log("interpose: no __interpose section found");
        return;
    }

    const interpose_pair_t *pairs = (const interpose_pair_t *)sec_data;
    size_t pair_count = sec_size / sizeof(interpose_pair_t);
    g_entry_count = 0;
    g_cgl_flush_drawable = NULL;

    for (size_t i = 0; i < pair_count && g_entry_count < MAX_INTERPOSE_ENTRIES; i++) {
        Dl_info di;
        if (pairs[i].replacement == NULL || pairs[i].replacee == NULL) {
            continue;
        }
        if (dladdr(pairs[i].replacee, &di) == 0 || di.dli_sname == NULL) {
            continue;
        }
        g_entries[g_entry_count].symbol_name = di.dli_sname;
        g_entries[g_entry_count].replacement = (void *)pairs[i].replacement;
        if (strcmp(di.dli_sname, "CGLFlushDrawable") == 0) {
            g_cgl_flush_drawable = (void *)pairs[i].replacement;
        }
        g_entry_count++;
    }

    if (g_entry_count == 0) {
        gluon_overlay_log("interpose: no symbols resolved");
        return;
    }

    uint32_t image_count = _dyld_image_count();
    for (uint32_t i = 0; i < image_count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (is_excluded_image(name)) {
            continue;
        }
        rebind_image(
            (const struct mach_header_64 *)_dyld_get_image_header(i),
            _dyld_get_image_vmaddr_slide(i));
    }

    if (!g_callback_registered) {
        g_callback_registered = true;
        _dyld_register_func_for_add_image(on_image_added);
    }

    gluon_overlay_log("interpose: applied %zu entries", g_entry_count);
}

void *gluon_overlay_get_cgl_flush_drawable(void)
{
    return g_cgl_flush_drawable;
}
