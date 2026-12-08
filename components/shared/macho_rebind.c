#include "macho_rebind.h"

#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <stdbool.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    const struct symtab_command *symtab;
    const struct dysymtab_command *dysymtab;
    const struct nlist_64 *syms;
    const char *strs;
    const uint32_t *indirect;
} SymbolTables;

static const struct load_command *next_command(const struct load_command *lc) {
    return (const void *)((const char *)lc + lc->cmdsize);
}

static bool find_symbol_tables(const struct mach_header_64 *mh, intptr_t slide, SymbolTables *out) {
    const struct segment_command_64 *linkedit = NULL;
    out->symtab = NULL;
    out->dysymtab = NULL;
    const struct load_command *lc = (const void *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, lc = next_command(lc)) {
        if (lc->cmd == LC_SYMTAB) {
            out->symtab = (const void *)lc;
        } else if (lc->cmd == LC_DYSYMTAB) {
            out->dysymtab = (const void *)lc;
        } else if (lc->cmd == LC_SEGMENT_64 &&
                   strcmp(((const struct segment_command_64 *)lc)->segname, SEG_LINKEDIT) == 0) {
            linkedit = (const void *)lc;
        }
    }
    if (out->symtab == NULL || out->dysymtab == NULL || linkedit == NULL) return false;

    uintptr_t base = (uintptr_t)slide + (uintptr_t)linkedit->vmaddr - (uintptr_t)linkedit->fileoff;
    out->syms = (const void *)(base + out->symtab->symoff);
    out->strs = (const char *)(base + out->symtab->stroff);
    out->indirect = (const void *)(base + out->dysymtab->indirectsymoff);
    return true;
}

/* The symbol the pointer at index k of a symbol-pointer section stands for, or NULL for a local or absolute entry. */
static const char *pointer_symbol(const struct section_64 *sec, uint32_t k, const SymbolTables *t) {
    uint64_t indirect_idx = (uint64_t)sec->reserved1 + k;
    if (indirect_idx >= t->dysymtab->nindirectsyms) return NULL;
    uint32_t sym_idx = t->indirect[indirect_idx];
    if (sym_idx == INDIRECT_SYMBOL_LOCAL || sym_idx == INDIRECT_SYMBOL_ABS || sym_idx >= t->symtab->nsyms) {
        return NULL;
    }
    uint32_t str_off = t->syms[sym_idx].n_un.n_strx;
    return str_off < t->symtab->strsize ? t->strs + str_off : NULL;
}

static const void *replacement_for(const char *mangled, const GluonRebinding *rebindings, size_t count) {
    if (mangled == NULL || mangled[0] != '_') return NULL;
    for (size_t i = 0; i < count; i++) {
        if (strcmp(mangled + 1, rebindings[i].symbol) == 0) return rebindings[i].replacement;
    }
    return NULL;
}

static bool write_pointer(void **slot, const void *value) {
    mach_port_t task = mach_task_self();
    vm_size_t page_size = (vm_size_t)getpagesize();
    vm_address_t page = (vm_address_t)((uintptr_t)slot & ~(uintptr_t)(page_size - 1));

    vm_address_t region = page;
    vm_size_t region_size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t info_count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object_name = MACH_PORT_NULL;
    kern_return_t kr = vm_region_64(task, &region, &region_size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info,
                                    &info_count, &object_name);
    if (object_name != MACH_PORT_NULL) mach_port_deallocate(task, object_name);
    if (kr != KERN_SUCCESS) return false;

    if ((info.protection & VM_PROT_WRITE) != 0) {
        *slot = (void *)value;
        return true;
    }
    /* VM_PROT_COPY gives a private copy of a page shared with other processes; plain RW suffices for the rest. */
    if (vm_protect(task, page, page_size, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS &&
        vm_protect(task, page, page_size, FALSE, VM_PROT_READ | VM_PROT_WRITE) != KERN_SUCCESS) {
        return false;
    }
    *slot = (void *)value;
    vm_protect(task, page, page_size, FALSE, info.protection);
    return true;
}

static size_t rebind_section(const struct section_64 *sec, intptr_t slide, const SymbolTables *t,
                             const GluonRebinding *rebindings, size_t count) {
    void **pointers = (void **)((uintptr_t)slide + (uintptr_t)sec->addr);
    size_t changed = 0;
    for (uint32_t k = 0; k < sec->size / sizeof(void *); k++) {
        const void *replacement = replacement_for(pointer_symbol(sec, k, t), rebindings, count);
        if (replacement != NULL && pointers[k] != replacement && write_pointer(&pointers[k], replacement)) {
            changed++;
        }
    }
    return changed;
}

size_t gluon_macho_rebind(const struct mach_header_64 *mh, intptr_t slide, const GluonRebinding *rebindings,
                          size_t count) {
    SymbolTables tables;
    if (mh == NULL || mh->magic != MH_MAGIC_64 || !find_symbol_tables(mh, slide, &tables)) return 0;

    size_t changed = 0;
    const struct load_command *lc = (const void *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, lc = next_command(lc)) {
        if (lc->cmd != LC_SEGMENT_64) continue;
        const struct segment_command_64 *seg = (const void *)lc;
        const struct section_64 *sec = (const void *)(seg + 1);
        for (uint32_t j = 0; j < seg->nsects; j++, sec++) {
            uint32_t type = sec->flags & SECTION_TYPE;
            if (type == S_LAZY_SYMBOL_POINTERS || type == S_NON_LAZY_SYMBOL_POINTERS) {
                changed += rebind_section(sec, slide, &tables, rebindings, count);
            }
        }
    }
    return changed;
}
