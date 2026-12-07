#include "core/enabler_io.h"
#include "locator/anchor_db.h"
#include "locator/macho_scan.h"
#include "locator/steamclient_locate.h"

#include <fcntl.h>
#include <libkern/OSByteOrder.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <mach/machine.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

enum { ANCHOR_JSON_MAX_BYTES = 1024 * 1024 };

static bool find_arm64_slice(const uint8_t *buf, size_t file_size, size_t *out_off, size_t *out_size) {
    if (file_size < sizeof(struct mach_header_64)) return false;
    uint32_t magic = *(const uint32_t *)buf;
    if (magic == MH_MAGIC_64) {
        const struct mach_header_64 *mh = (const struct mach_header_64 *)buf;
        if (mh->cputype != CPU_TYPE_ARM64) return false;
        *out_off = 0;
        *out_size = file_size;
        return true;
    }
    if (magic != FAT_MAGIC && magic != FAT_CIGAM) return false;

    const struct fat_header *fh = (const struct fat_header *)buf;
    uint32_t nfat = OSSwapBigToHostInt32(fh->nfat_arch);
    size_t table_bytes = sizeof(*fh) + (size_t)nfat * sizeof(struct fat_arch);
    if (nfat > 16 || table_bytes > file_size) return false;

    const struct fat_arch *arches = (const struct fat_arch *)(fh + 1);
    for (uint32_t i = 0; i < nfat; i++) {
        cpu_type_t cpu = (cpu_type_t)OSSwapBigToHostInt32((uint32_t)arches[i].cputype);
        uint32_t off = OSSwapBigToHostInt32(arches[i].offset);
        uint32_t sz = OSSwapBigToHostInt32(arches[i].size);
        if (cpu == CPU_TYPE_ARM64 && (uint64_t)off + sz <= file_size) {
            *out_off = off;
            *out_size = sz;
            return true;
        }
    }
    return false;
}

static bool parse_macho_slice(const uint8_t *slice, size_t slice_size, MachoImage *out) {
    memset(out, 0, sizeof(*out));
    if (slice_size < sizeof(struct mach_header_64)) return false;
    const struct mach_header_64 *hdr = (const struct mach_header_64 *)slice;
    if (hdr->magic != MH_MAGIC_64 || hdr->cputype != CPU_TYPE_ARM64) return false;
    if (sizeof(*hdr) + hdr->sizeofcmds > slice_size) return false;

    const uint8_t *lc_ptr = slice + sizeof(*hdr);
    for (uint32_t c = 0; c < hdr->ncmds; c++) {
        const struct load_command *lc = (const struct load_command *)lc_ptr;
        if (lc->cmdsize < sizeof(*lc) || lc_ptr + lc->cmdsize > slice + slice_size) return false;
        if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
            if (strcmp(seg->segname, "__TEXT") == 0 &&
                sizeof(*seg) + (size_t)seg->nsects * sizeof(struct section_64) <= lc->cmdsize) {
                const struct section_64 *sects = (const struct section_64 *)(seg + 1);
                for (uint32_t s = 0; s < seg->nsects; s++) {
                    if ((uint64_t)sects[s].offset + sects[s].size > slice_size) continue;
                    if (strcmp(sects[s].sectname, "__text") == 0) {
                        out->text = slice + sects[s].offset;
                        out->text_size = (size_t)sects[s].size;
                        out->text_vmaddr = sects[s].addr;
                    } else if (strcmp(sects[s].sectname, "__cstring") == 0) {
                        out->cstring = slice + sects[s].offset;
                        out->cstring_size = (size_t)sects[s].size;
                        out->cstring_vmaddr = sects[s].addr;
                    }
                }
            }
        }
        lc_ptr += lc->cmdsize;
    }
    return out->text != NULL && out->cstring != NULL;
}

static void print_verified_fields(const AnchorDB *db, const SteamclientCtx *ctx) {
    printf("=== Verified fields (template steam_build=%s) ===\n", db->steam_build);
    printf("compat_enable: %s", ctx->compat_enable.ok ? "OK" : "FAIL");
    if (ctx->compat_enable.ok) {
        printf(" func_vm=0x%llx flag_offset=%u ctor_cset_vm=0x%llx ctor_cset_reg=w%u\n",
               (unsigned long long)ctx->compat_enable.func_vm, ctx->compat_enable.flag_offset,
               (unsigned long long)ctx->compat_enable.ctor_cset_vm, ctx->compat_enable.ctor_cset_reg);
    } else {
        printf(" (%s)\n", ctx->compat_enable.fail_reason ? ctx->compat_enable.fail_reason : "unknown");
    }

    printf("oslist_override: %s", ctx->oslist_override.ok ? "OK" : "FAIL");
    if (ctx->oslist_override.ok) {
        printf(" func_vm=0x%llx\n", (unsigned long long)ctx->oslist_override.func_vm);
    } else {
        printf(" (%s)\n", ctx->oslist_override.fail_reason ? ctx->oslist_override.fail_reason : "unknown");
    }

    printf("compat_webui: %s", ctx->compat_webui.ok ? "OK" : "FAIL");
    if (ctx->compat_webui.ok) {
        printf(" dispatch_vm=0x%llx recvpkt_vm=0x%llx broadcast_vm=0x%llx specify_vm=0x%llx async_send_vm=0x%llx\n",
               (unsigned long long)ctx->compat_webui.dispatch_vm, (unsigned long long)ctx->compat_webui.recvpkt_vm,
               (unsigned long long)ctx->compat_webui.broadcast_vm, (unsigned long long)ctx->compat_webui.specify_vm,
               (unsigned long long)ctx->compat_webui.async_send_vm);
        printf("  helpers: msg_ctor_pkt=0x%llx msg_body_data=0x%llx msg_body_size=0x%llx msg_dtor=0x%llx\n",
               (unsigned long long)ctx->compat_webui.msg_ctor_pkt_vm,
               (unsigned long long)ctx->compat_webui.msg_body_data_vm,
               (unsigned long long)ctx->compat_webui.msg_body_size_vm,
               (unsigned long long)ctx->compat_webui.msg_dtor_vm);
        printf("  reply: msg_ctor_reply=0x%llx op_new=0x%llx vec_set_count=0x%llx\n",
               (unsigned long long)ctx->compat_webui.msg_ctor_reply_vm,
               (unsigned long long)ctx->compat_webui.op_new_vm,
               (unsigned long long)ctx->compat_webui.vec_set_count_vm);
        printf("  offsets: tools_vec_offset=%u mappings_map_offset=%u msg_body_vec_offset=%u "
               "reply_msg_type=%u reply_alloc_size=%u\n",
               ctx->compat_webui.tools_vec_offset, ctx->compat_webui.mappings_map_offset,
               ctx->compat_webui.msg_body_vec_offset, ctx->compat_webui.reply_msg_type,
               ctx->compat_webui.reply_alloc_size);
    } else {
        printf(" (%s)\n", ctx->compat_webui.fail_reason ? ctx->compat_webui.fail_reason : "unknown");
    }

    printf("terminate_fallback: %s", ctx->terminate.ok ? "OK" : "FAIL");
    if (ctx->terminate.ok) {
        printf(" func_vm=0x%llx kill_timeout_ms=%u\n",
               (unsigned long long)ctx->terminate.func_vm, db->terminate_fallback.kill_timeout_ms);
    } else {
        printf(" (%s)\n", ctx->terminate.fail_reason ? ctx->terminate.fail_reason : "unknown");
    }
}

static void print_unverified_checklist(const AnchorDB *db, const SteamclientCtx *ctx) {
    const CompatWebuiUnverifiedLayout *ul = &db->compat_webui.unverified_layout;
    printf("\n=== unverified_layout manual checklist ===\n");
    printf("[1] BDispatchMessage (0x%llx) & CProtoBufMsg ctor/async_send (0x%llx):\n",
           (unsigned long long)ctx->compat_webui.dispatch_vm,
           (unsigned long long)ctx->compat_webui.async_send_vm);
    printf("    req_msg_stack_size=%u req_invalid_offset=%u msg_header_offset=%u msg_type_offset=%u "
           "msg_body_vec_bytes=%u\n",
           ul->req_msg_stack_size, ul->req_invalid_offset, ul->msg_header_offset, ul->msg_type_offset,
           ul->msg_body_vec_bytes);
    printf("    hdr_target_name_offset=%u hdr_eresult_offset=%u hdr_flags_offset=%u hdr_flags_mask=%u\n",
           ul->hdr_target_name_offset, ul->hdr_eresult_offset, ul->hdr_flags_offset, ul->hdr_flags_mask);
    printf("    cpp_string_sso_flag_offset=%u\n", ul->cpp_string_sso_flag_offset);
    printf("[2] CCompatManager::Validate / GetOSListOverrideForApp (0x%llx) & InternalSpecifyCompatTool (0x%llx):\n",
           (unsigned long long)ctx->oslist_override.func_vm,
           (unsigned long long)ctx->compat_webui.specify_vm);
    printf("    tools_vec_elems_offset=%u tools_vec_count_offset=%u tool_entry_stride=%u "
           "tool_name_offset=%u tool_display_name_offset=%u\n",
           ul->tools_vec_elems_offset, ul->tools_vec_count_offset, ul->tool_entry_stride,
           ul->tool_name_offset, ul->tool_display_name_offset);
    printf("    map_nodes_offset=%u map_count_offset=%u map_node_stride=%u "
           "map_node_key_offset=%u map_node_val_offset=%u mapping_name_offset=%u specify_priority=%d\n",
           ul->map_nodes_offset, ul->map_count_offset, ul->map_node_stride,
           ul->map_node_key_offset, ul->map_node_val_offset, ul->mapping_name_offset, ul->specify_priority);
    printf("[3] CWebUITransport::ThreadedBroadcastNotification (0x%llx) MessageLite vtable:\n",
           (unsigned long long)ctx->compat_webui.broadcast_vm);
    printf("    vtable_dtor_slot=%u vtable_type_name_slot=%u vtable_byte_size_slot=%u vtable_serialize_slot=%u\n",
           ul->vtable_dtor_slot, ul->vtable_type_name_slot, ul->vtable_byte_size_slot, ul->vtable_serialize_slot);
}

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: %s <steamclient.dylib> <base-anchor.json>\n", argv[0]);
        return 2;
    }

    char *json = enabler_read_file_bounded(argv[2], ANCHOR_JSON_MAX_BYTES, NULL);
    if (!json) {
        fprintf(stderr, "error: cannot read anchor file '%s'\n", argv[2]);
        return 1;
    }
    AnchorDB db;
    char err[192];
    bool parsed = anchor_db_parse_json(json, &db, err, sizeof(err));
    free(json);
    if (!parsed) {
        fprintf(stderr, "error: invalid anchor file '%s': %s\n", argv[2], err);
        return 1;
    }

    int fd = open(argv[1], O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd, &st) != 0 || st.st_size <= 0) {
        if (fd >= 0) close(fd);
        fprintf(stderr, "error: cannot open '%s'\n", argv[1]);
        return 1;
    }
    size_t file_size = (size_t)st.st_size;
    void *mapped = mmap(NULL, file_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) {
        fprintf(stderr, "error: mmap failed for '%s'\n", argv[1]);
        return 1;
    }

    size_t slice_off = 0, slice_size = 0;
    MachoImage sc;
    bool ok = find_arm64_slice((const uint8_t *)mapped, file_size, &slice_off, &slice_size) &&
              parse_macho_slice((const uint8_t *)mapped + slice_off, slice_size, &sc);
    if (!ok) {
        munmap(mapped, file_size);
        fprintf(stderr, "error: no valid arm64 Mach-O slice in '%s'\n", argv[1]);
        return 1;
    }

    SteamclientCtx ctx;
    steamclient_locate_all(&sc, &db, &ctx);
    print_verified_fields(&db, &ctx);
    print_unverified_checklist(&db, &ctx);
    munmap(mapped, file_size);

    return (ctx.compat_enable.ok && ctx.oslist_override.ok && ctx.compat_webui.ok && ctx.terminate.ok) ? 0 : 1;
}
