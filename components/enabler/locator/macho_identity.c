#include "locator/macho_identity.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <libkern/OSByteOrder.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/machine.h>

enum {
    /* Universal binaries hold a handful of slices; more means the header is not a fat header. */
    FAT_MAX_SLICES = 16,
    /* The fat header and its slice table fit well inside the first page. */
    FILE_HEAD_BYTES = 4096,
    /* Load commands of a large dylib take tens of kilobytes; more means the header is damaged. */
    LOAD_COMMANDS_MAX_BYTES = 256 * 1024,
};

bool macho_uuid_from_header(const struct mach_header_64 *hdr, size_t available, MachoUuid *out) {
    memset(out, 0, sizeof(*out));
    if (!hdr || hdr->magic != MH_MAGIC_64) return false;
    if (available && (available < sizeof(*hdr) || hdr->sizeofcmds > available - sizeof(*hdr))) return false;
    const uint8_t *cmd = (const uint8_t *)(hdr + 1);
    const uint8_t *end = cmd + hdr->sizeofcmds;
    for (uint32_t c = 0; c < hdr->ncmds; c++) {
        const struct load_command *lc = (const struct load_command *)cmd;
        if ((size_t)(end - cmd) < sizeof(*lc) || lc->cmdsize < sizeof(*lc) || lc->cmdsize > (size_t)(end - cmd)) {
            return false;
        }
        if (lc->cmd == LC_UUID && lc->cmdsize >= sizeof(struct uuid_command)) {
            memcpy(out->bytes, ((const struct uuid_command *)lc)->uuid, sizeof(out->bytes));
            return true;
        }
        cmd += lc->cmdsize;
    }
    return false;
}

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

bool macho_arm64_slice_range(const uint8_t *head, size_t head_size, uint64_t *out_offset, uint64_t *out_size) {
    *out_offset = 0;
    *out_size = 0;
    uint32_t magic = 0;
    if (head_size < sizeof(magic)) return false;
    memcpy(&magic, head, sizeof(magic));
    if (magic == MH_MAGIC_64) {
        struct mach_header_64 hdr;
        if (head_size < sizeof(hdr)) return false;
        memcpy(&hdr, head, sizeof(hdr));
        return hdr.cputype == CPU_TYPE_ARM64;
    }
    if (magic != FAT_CIGAM) return false; /* fat headers are big-endian */
    struct fat_header fat;
    if (head_size < sizeof(fat)) return false;
    memcpy(&fat, head, sizeof(fat));
    uint32_t count = OSSwapBigToHostInt32(fat.nfat_arch);
    if (count > FAT_MAX_SLICES || sizeof(fat) + (size_t)count * sizeof(struct fat_arch) > head_size) return false;
    for (uint32_t i = 0; i < count; i++) {
        struct fat_arch arch;
        memcpy(&arch, head + sizeof(fat) + (size_t)i * sizeof(arch), sizeof(arch));
        if ((cpu_type_t)OSSwapBigToHostInt32((uint32_t)arch.cputype) == CPU_TYPE_ARM64) {
            *out_offset = OSSwapBigToHostInt32(arch.offset);
            *out_size = OSSwapBigToHostInt32(arch.size);
            return *out_size != 0;
        }
    }
    return false;
}

static bool read_exact(int fd, uint64_t offset, void *buf, size_t len) {
    uint8_t *p = buf;
    while (len > 0) {
        ssize_t n = pread(fd, p, len, (off_t)offset);
        if (n <= 0) return false;
        p += n;
        offset += (uint64_t)n;
        len -= (size_t)n;
    }
    return true;
}

bool macho_file_arm64_uuid(const char *path, MachoUuid *out) {
    memset(out, 0, sizeof(*out));
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    uint8_t head[FILE_HEAD_BYTES];
    ssize_t head_len = pread(fd, head, sizeof(head), 0);
    uint64_t offset = 0, size = 0;
    struct mach_header_64 hdr;
    bool ok = head_len > 0 && macho_arm64_slice_range(head, (size_t)head_len, &offset, &size) &&
              read_exact(fd, offset, &hdr, sizeof(hdr)) && hdr.magic == MH_MAGIC_64 &&
              hdr.sizeofcmds <= LOAD_COMMANDS_MAX_BYTES;
    if (ok) {
        size_t total = sizeof(hdr) + hdr.sizeofcmds;
        uint8_t *headers = malloc(total);
        ok = headers && read_exact(fd, offset, headers, total) &&
             macho_uuid_from_header((const struct mach_header_64 *)(const void *)headers, total, out);
        free(headers);
    }
    close(fd);
    return ok;
}

static int hex_value(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

bool macho_uuid_parse(const char *text, MachoUuid *out) {
    memset(out, 0, sizeof(*out));
    if (!text || strlen(text) != MACHO_UUID_TEXT_BYTES - 1) return false;
    size_t byte = 0;
    for (size_t i = 0; i < MACHO_UUID_TEXT_BYTES - 1; i++) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (text[i] != '-') return false;
            continue;
        }
        int hi = hex_value(text[i]);
        int lo = hex_value(text[i + 1]);
        if (hi < 0 || lo < 0) return false;
        out->bytes[byte++] = (uint8_t)((hi << 4) | lo);
        i++;
    }
    return byte == sizeof(out->bytes);
}

void macho_uuid_format(const MachoUuid *uuid, char out[MACHO_UUID_TEXT_BYTES]) {
    const uint8_t *b = uuid->bytes;
    snprintf(out, MACHO_UUID_TEXT_BYTES, "%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X", b[0],
             b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]);
}

bool macho_uuid_equal(const MachoUuid *a, const MachoUuid *b) {
    return memcmp(a->bytes, b->bytes, sizeof(a->bytes)) == 0;
}
