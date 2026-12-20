#include "tools/macho_stubs.h"

#include <stdbool.h>
#include <string.h>

#include <mach-o/loader.h>
#include <mach-o/nlist.h>

/* The symbol tables of an image read from disk and the symbol stub section that holds stub_vmaddr. */
typedef struct {
    const struct symtab_command *symtab;
    const struct dysymtab_command *dysymtab;
    const struct section_64 *stubs;
} StubTables;

static void note_stub_section(const struct segment_command_64 *seg, uint64_t stub_vmaddr, StubTables *t) {
    const struct section_64 *sect = (const struct section_64 *)(seg + 1);
    for (uint32_t i = 0; i < seg->nsects; i++, sect++) {
        if ((sect->flags & SECTION_TYPE) == S_SYMBOL_STUBS && sect->reserved2 && stub_vmaddr >= sect->addr &&
            stub_vmaddr < sect->addr + sect->size) {
            t->stubs = sect;
        }
    }
}

static bool find_stub_tables(const uint8_t *image, size_t image_size, uint64_t stub_vmaddr, StubTables *t) {
    const struct mach_header_64 *hdr = (const struct mach_header_64 *)(const void *)image;
    memset(t, 0, sizeof(*t));
    if (image_size < sizeof(*hdr) || hdr->magic != MH_MAGIC_64 || hdr->sizeofcmds > image_size - sizeof(*hdr)) {
        return false;
    }
    const uint8_t *cmd = (const uint8_t *)(hdr + 1), *end = cmd + hdr->sizeofcmds;
    for (uint32_t c = 0; c < hdr->ncmds; c++) {
        const struct load_command *lc = (const struct load_command *)(const void *)cmd;
        if ((size_t)(end - cmd) < sizeof(*lc) || lc->cmdsize < sizeof(*lc) || lc->cmdsize > (size_t)(end - cmd)) {
            return false;
        }
        if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)(const void *)lc;
            if (sizeof(*seg) + (size_t)seg->nsects * sizeof(struct section_64) <= lc->cmdsize) {
                note_stub_section(seg, stub_vmaddr, t);
            }
        } else if (lc->cmd == LC_SYMTAB && lc->cmdsize >= sizeof(struct symtab_command)) {
            t->symtab = (const struct symtab_command *)(const void *)lc;
        } else if (lc->cmd == LC_DYSYMTAB && lc->cmdsize >= sizeof(struct dysymtab_command)) {
            t->dysymtab = (const struct dysymtab_command *)(const void *)lc;
        }
        cmd += lc->cmdsize;
    }
    return t->symtab && t->dysymtab && t->stubs;
}

const char *macho_stub_import_name(const uint8_t *image, size_t image_size, uint64_t stub_vmaddr) {
    StubTables t;
    if (!find_stub_tables(image, image_size, stub_vmaddr, &t)) return NULL;
    uint64_t offset = stub_vmaddr - t.stubs->addr;
    if (offset % t.stubs->reserved2) return NULL;
    uint64_t indirect = t.stubs->reserved1 + offset / t.stubs->reserved2;
    if (indirect >= t.dysymtab->nindirectsyms ||
        t.dysymtab->indirectsymoff + (indirect + 1) * sizeof(uint32_t) > image_size) {
        return NULL;
    }
    uint32_t symbol = 0;
    memcpy(&symbol, image + t.dysymtab->indirectsymoff + indirect * sizeof(uint32_t), sizeof(symbol));
    if (symbol >= t.symtab->nsyms || t.symtab->symoff + ((uint64_t)symbol + 1) * sizeof(struct nlist_64) > image_size) {
        return NULL;
    }
    struct nlist_64 entry;
    memcpy(&entry, image + t.symtab->symoff + (uint64_t)symbol * sizeof(entry), sizeof(entry));
    uint64_t name = (uint64_t)t.symtab->stroff + entry.n_un.n_strx;
    if (entry.n_un.n_strx >= t.symtab->strsize || name >= image_size) return NULL;
    const char *text = (const char *)image + name;
    return memchr(text, '\0', image_size - name) ? text : NULL;
}
