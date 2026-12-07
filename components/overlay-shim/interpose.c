#include "interpose.h"
#include "overlay_limits.h"
#include "overlay_log.h"

#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    const void *replacement;
    const void *replacee;
} interpose_pair_t;

typedef struct {
    const struct symtab_command *st;
    const struct dysymtab_command *dst;
    const struct nlist_64 *syms;
    const char *strs;
    const uint32_t *ind;
} macho_sym_tables_t;

static os_unfair_lock g_interpose_lock = OS_UNFAIR_LOCK_INIT;
static GluonInterposeEntry g_entries[GLUON_MAX_INTERPOSE_ENTRIES];
static size_t g_entry_count = 0;
static _Atomic(uintptr_t) g_cgl_flush_drawable = 0;
static atomic_bool g_logged_interpose_full = false;

static bool is_excluded_image(const char *path)
{
    if (path == NULL) return true;
    if (strncmp(path, "/System/Library/", 16) == 0 || strncmp(path, "/usr/lib/", 9) == 0) {
        return true;
    }
    return strstr(path, "gameoverlayrenderer") != NULL || strstr(path, "libgluon_overlay_shim") != NULL;
}

static const void *lookup_replacement(const GluonInterposeEntry *entries, size_t count, const char *sym_name)
{
    if (sym_name == NULL || sym_name[0] != '_') return NULL;
    const char *unprefixed = sym_name + 1;
    for (size_t i = 0; i < count; i++) {
        if (strcmp(unprefixed, entries[i].symbol_name) == 0) {
            return entries[i].replacement;
        }
    }
    return NULL;
}

static bool write_pointer_slot(void **slot, const void *value, void *ctx)
{
    vm_size_t page_size = *(const vm_size_t *)ctx;
    vm_address_t page_addr = (vm_address_t)((uintptr_t)slot & ~(uintptr_t)(page_size - 1));
    vm_address_t region_addr = page_addr;
    vm_size_t region_size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t info_count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object_name = MACH_PORT_NULL;

    kern_return_t kr = vm_region_64(mach_task_self(), &region_addr, &region_size, VM_REGION_BASIC_INFO_64,
                                    (vm_region_info_t)&info, &info_count, &object_name);
    if (object_name != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), object_name);
    if (kr != KERN_SUCCESS) return false;

    vm_prot_t orig_prot = info.protection;
    if ((orig_prot & VM_PROT_WRITE) != 0) {
        *slot = (void *)value;
        return true;
    }

    kr = vm_protect(mach_task_self(), page_addr, page_size, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        kr = vm_protect(mach_task_self(), page_addr, page_size, FALSE, VM_PROT_READ | VM_PROT_WRITE);
        if (kr != KERN_SUCCESS) return false;
    }

    *slot = (void *)value;
    vm_protect(mach_task_self(), page_addr, page_size, FALSE, orig_prot);
    return true;
}

static bool find_macho_sym_tables(const struct mach_header_64 *mh, intptr_t slide, macho_sym_tables_t *out)
{
    const struct load_command *lc = (const void *)(mh + 1);
    const struct symtab_command *st = NULL;
    const struct dysymtab_command *dst = NULL;
    const struct segment_command_64 *link = NULL;

    for (uint32_t i = 0; i < mh->ncmds; i++) {
        if (lc->cmd == LC_SYMTAB) st = (const void *)lc;
        else if (lc->cmd == LC_DYSYMTAB) dst = (const void *)lc;
        else if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const void *)lc;
            if (strcmp(seg->segname, "__LINKEDIT") == 0) link = seg;
        }
        lc = (const void *)((const char *)lc + lc->cmdsize);
    }
    if (st == NULL || dst == NULL || link == NULL) return false;

    uintptr_t link_base = (uintptr_t)slide + (uintptr_t)link->vmaddr - (uintptr_t)link->fileoff;
    out->st = st;
    out->dst = dst;
    out->syms = (const void *)(link_base + st->symoff);
    out->strs = (const char *)(link_base + st->stroff);
    out->ind = (const void *)(link_base + dst->indirectsymoff);
    return true;
}

static size_t rebind_section_ptrs(const struct section_64 *sec, intptr_t slide, const macho_sym_tables_t *tbl,
                                  const GluonInterposeEntry *entries, size_t entry_count,
                                  GluonWriteSlotFn write_fn, void *write_ctx)
{
    void **ptrs = (void **)((uintptr_t)slide + (uintptr_t)sec->addr);
    uint32_t count = (uint32_t)(sec->size / sizeof(void *));
    size_t rebound = 0;

    for (uint32_t k = 0; k < count; k++) {
        if ((uint64_t)sec->reserved1 + k >= tbl->dst->nindirectsyms) break;
        uint32_t sym_idx = tbl->ind[sec->reserved1 + k];
        if (sym_idx == INDIRECT_SYMBOL_LOCAL || sym_idx == INDIRECT_SYMBOL_ABS || sym_idx >= tbl->st->nsyms) {
            continue;
        }
        uint32_t str_off = tbl->syms[sym_idx].n_un.n_strx;
        if (str_off >= tbl->st->strsize) continue;
        const void *replacement = lookup_replacement(entries, entry_count, tbl->strs + str_off);
        if (replacement == NULL || ptrs[k] == replacement) continue;
        if (write_fn(&ptrs[k], replacement, write_ctx)) rebound++;
    }
    return rebound;
}

size_t gluon_overlay_rebind_macho_image(const struct mach_header_64 *mh, intptr_t slide,
                                        const GluonInterposeEntry *entries, size_t entry_count,
                                        GluonWriteSlotFn write_fn, void *write_ctx)
{
    if (mh == NULL || mh->magic != MH_MAGIC_64 || !entries || entry_count == 0 || !write_fn) return 0;

    macho_sym_tables_t tbl;
    if (!find_macho_sym_tables(mh, slide, &tbl)) return 0;

    size_t rebound = 0;
    const struct load_command *lc = (const void *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *sg = (const void *)lc;
            const struct section_64 *sec = (const void *)(sg + 1);
            for (uint32_t j = 0; j < sg->nsects; j++, sec++) {
                uint32_t sec_type = sec->flags & SECTION_TYPE;
                if (sec_type == S_LAZY_SYMBOL_POINTERS || sec_type == S_NON_LAZY_SYMBOL_POINTERS) {
                    rebound += rebind_section_ptrs(sec, slide, &tbl, entries, entry_count, write_fn, write_ctx);
                }
            }
        }
        lc = (const void *)((const char *)lc + lc->cmdsize);
    }
    return rebound;
}

void gluon_overlay_interpose_on_image(const struct mach_header *mh, intptr_t slide)
{
    Dl_info di;
    if (dladdr(mh, &di) == 0 || is_excluded_image(di.dli_fname)) return;
    vm_size_t page_size = (vm_size_t)getpagesize();
    os_unfair_lock_lock(&g_interpose_lock);
    if (g_entry_count > 0) {
        gluon_overlay_rebind_macho_image((const struct mach_header_64 *)mh, slide,
                                         g_entries, g_entry_count, write_pointer_slot, &page_size);
    }
    os_unfair_lock_unlock(&g_interpose_lock);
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

static size_t collect_interpose_entries_locked(const interpose_pair_t *pairs, size_t pair_count)
{
    g_entry_count = 0;
    atomic_store_explicit(&g_cgl_flush_drawable, 0, memory_order_release);

    for (size_t i = 0; i < pair_count; i++) {
        if (g_entry_count >= GLUON_MAX_INTERPOSE_ENTRIES) {
            gluon_overlay_log_overflow_once(&g_logged_interpose_full, "interpose: entry table",
                                            GLUON_MAX_INTERPOSE_ENTRIES);
            break;
        }
        Dl_info di;
        if (pairs[i].replacement == NULL || pairs[i].replacee == NULL) continue;
        if (dladdr(pairs[i].replacee, &di) == 0 || di.dli_sname == NULL) continue;

        g_entries[g_entry_count].symbol_name = di.dli_sname;
        g_entries[g_entry_count].replacement = (void *)pairs[i].replacement;
        if (strcmp(di.dli_sname, "CGLFlushDrawable") == 0) {
            atomic_store_explicit(&g_cgl_flush_drawable, (uintptr_t)pairs[i].replacement, memory_order_release);
        }
        g_entry_count++;
    }
    return g_entry_count;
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
    if (sec_data == NULL) sec_data = getsectiondata(overlay_mh, "__DATA_CONST", "__interpose", &sec_size);
    if (sec_data == NULL || sec_size < sizeof(interpose_pair_t)) {
        gluon_overlay_log("interpose: no __interpose section found");
        return;
    }

    const interpose_pair_t *pairs = (const interpose_pair_t *)sec_data;
    size_t pair_count = sec_size / sizeof(interpose_pair_t);

    os_unfair_lock_lock(&g_interpose_lock);
    size_t applied_count = collect_interpose_entries_locked(pairs, pair_count);
    if (applied_count == 0) {
        os_unfair_lock_unlock(&g_interpose_lock);
        gluon_overlay_log("interpose: no symbols resolved");
        return;
    }

    vm_size_t page_size = (vm_size_t)getpagesize();
    uint32_t image_count = _dyld_image_count();
    for (uint32_t i = 0; i < image_count; i++) {
        if (is_excluded_image(_dyld_get_image_name(i))) continue;
        gluon_overlay_rebind_macho_image((const struct mach_header_64 *)_dyld_get_image_header(i),
                                         _dyld_get_image_vmaddr_slide(i), g_entries, g_entry_count,
                                         write_pointer_slot, &page_size);
    }
    os_unfair_lock_unlock(&g_interpose_lock);
    gluon_overlay_log("interpose: applied %zu entries", applied_count);
}

void *gluon_overlay_get_cgl_flush_drawable(void)
{
    return (void *)atomic_load_explicit(&g_cgl_flush_drawable, memory_order_acquire);
}
