/* anchor_probe: runs the enabler's locators against a steamclient.dylib on disk and prints what they found, then
 * the anchor values they cannot verify. Given the build's `steamui` directory, it also applies the webpatch rules to
 * its scripts. Used to write the anchor file of a new Steam build (docs/ANCHOR-MAINTENANCE.md), by hand and by
 * scripts/check-steam-client.sh, which reads the "name: FAIL (reason)" lines. */

#include "locator/anchor_db.h"
#include "locator/macho_identity.h"
#include "locator/macho_scan.h"
#include "locator/steamclient_locate.h"
#include "locator/steamservice_locate.h"
#include "tools/macho_stubs.h"
#include "tools/steamui_check.h"

#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

typedef unsigned long long u64;

/* The arm64 slice of a thin or universal Mach-O file mapped at file. */
static bool arm64_slice(const uint8_t *file, size_t size, const uint8_t **slice, size_t *slice_size) {
    uint64_t offset, length;
    if (!macho_arm64_slice_range(file, size, &offset, &length)) return false;
    if (length == 0) length = size - (offset < size ? offset : size); /* a thin file runs to its end */
    if (offset >= size || length > size - offset) return false;
    *slice = file + offset;
    *slice_size = (size_t)length;
    return true;
}

/* Prints "name: OK" or "name: FAIL (reason)" and returns whether it was located. */
static bool print_result(const char *name, const char *failure) {
    if (failure) {
        printf("%s: FAIL (%s)\n", name, failure);
    } else {
        printf("%s: OK\n", name);
    }
    return failure == NULL;
}

static void print_verified(const AnchorDB *db, const SteamclientCtx *ctx) {
    printf("=== Verified against %s ===\n", db->steam_build);
    const CompatEnableLoc *ce = &ctx->compat_enable;
    if (print_result("compat_enable", ce->failure)) {
        printf("  function=0x%llx constructor_flag=0x%llx (w%u)\n", (u64)ce->func_vm, (u64)ce->ctor_cset_vm,
               ce->ctor_cset_reg);
        printf("  read from the code: flag_offset=%u\n", ce->flag_offset);
    }
    const OslistOverrideLoc *oo = &ctx->oslist_override;
    if (print_result("oslist_override", oo->failure)) printf("  function=0x%llx\n", (u64)oo->func_vm);
    const CompatWebuiLoc *w = &ctx->compat_webui;
    if (print_result("compat_webui", w->failure)) {
        printf("  dispatch=0x%llx recvpkt=0x%llx broadcast=0x%llx specify=0x%llx async_send=0x%llx\n",
               (u64)w->dispatch_vm, (u64)w->recvpkt_vm, (u64)w->broadcast_vm, (u64)w->specify_vm,
               (u64)w->async_send_vm);
        const CompatWebuiAnchor *a = &db->compat_webui;
        printf("  msg_body_vec_offset=%u reply_msg_type=%u reply_alloc_size=%u\n", a->msg_body_vec_offset,
               a->reply_msg_type, a->reply_alloc_size);
        printf("  read from the code: tools_vec_offset=%u mappings_map_offset=%u tool_entry_stride=%u "
               "tool_name_offset=%u tool_display_name_offset=%u\n",
               w->tools_vec_offset, w->mappings_map_offset, w->tool_entry_stride, w->tool_name_offset,
               w->tool_display_name_offset);
        printf("  read from the code: req_invalid_offset=%u msg_header_offset=%u hdr_target_name_offset=%u "
               "cpp_string_sso_flag_offset=%u\n",
               w->req_invalid_offset, w->msg_header_offset, w->hdr_target_name_offset, w->cpp_string_sso_flag_offset);
        printf("  read from the code: tools_vec_elems_offset=%u tools_vec_count_offset=%u map_nodes_offset=%u "
               "map_count_offset=%u map_node_stride=%u map_node_val_offset=%u\n",
               w->tools_vec_elems_offset, w->tools_vec_count_offset, w->map_nodes_offset, w->map_count_offset,
               w->map_node_stride, w->map_node_val_offset);
    }
    const TerminateLoc *t = &ctx->terminate;
    if (print_result("terminate_fallback", t->failure)) printf("  function=0x%llx\n", (u64)t->func_vm);
    const CegExtractLoc *c = &ctx->ceg_extract;
    if (print_result("ceg_extract", c->failure)) {
        printf("  stub=0x%llx\n", (u64)c->stub_vm);
        printf("  read from the code: path_offset=%u appid_offset=%u guid_drm_offset=%u guid_split_offset=%u "
               "guid_merge_offset=%u flags_offset=%u\n",
               c->path_offset, c->appid_offset, c->guid_drm_offset, c->guid_split_offset, c->guid_merge_offset,
               c->flags_offset);
    }
    const NativeBuildCheckLoc *n = &ctx->native_build_check;
    if (print_result("native_build_check", n->failure)) {
        printf("  platform_check=0x%llx build_check=0x%llx os_type=0x%llx os_compat=0x%llx\n",
               (u64)n->platform_check_vm, (u64)n->build_check_vm, (u64)n->os_type_vm, (u64)n->os_compat_vm);
        printf("  read from the code: app_cache_slot=0x%llx app_list_offset=%u app_cache_wait=0x%llx "
               "app_list_find=0x%llx build_os_type=%d\n",
               (u64)n->app_cache_slot_vm, n->app_list_offset, (u64)n->app_cache_wait_vm, (u64)n->app_list_find_vm,
               n->build_os_type);
    }
}

static const char *stub_name(const uint8_t *slice, size_t slice_size, uint64_t stub) {
    const char *name = stub ? macho_stub_import_name(slice, slice_size, stub) : NULL;
    return name ? name : "(not a stub)";
}

/* Same groups and order as the table in step 5 of docs/ANCHOR-MAINTENANCE.md. */
static void print_unverified(const AnchorDB *db, const SteamclientCtx *ctx, const uint8_t *slice, size_t slice_size) {
    const CompatWebuiUnverifiedLayout *l = &db->compat_webui.unverified_layout;
    const CompatWebuiLoc *w = &ctx->compat_webui;
    printf("\n=== Not verifiable by the probe: check these (docs/ANCHOR-MAINTENANCE.md, step 5) ===\n");
    /* Each group names the functions to read it in, so it is printed only when they were located. */
    if (w->failure || ctx->oslist_override.failure) {
        printf("compat_webui or oslist_override is not located: fix it first (step 4)\n");
    } else {
        printf("Messages, in BDispatchMessage 0x%llx and BAsyncSend 0x%llx:\n", (u64)w->dispatch_vm,
               (u64)w->async_send_vm);
        printf("  req_msg_stack_size=%u msg_type_offset=%u\n", l->req_msg_stack_size, l->msg_type_offset);
        printf("  hdr_eresult_offset=%u hdr_flags_offset=%u hdr_flags_mask=%u\n", l->hdr_eresult_offset,
               l->hdr_flags_offset, l->hdr_flags_mask);
        printf("Reply body, in the reply constructor 0x%llx:\n", (u64)w->msg_ctor_reply_vm);
        printf("  msg_body_vec_bytes=%u (the vector at msg_body_vec_offset=%u)\n", l->msg_body_vec_bytes,
               db->compat_webui.msg_body_vec_offset);
        printf("Mappings, in InternalSpecifyCompatTool 0x%llx:\n", (u64)w->specify_vm);
        printf("  map_node_key_offset=%u mapping_name_offset=%u specify_priority=%d\n", l->map_node_key_offset,
               l->mapping_name_offset, l->specify_priority);
        printf("Notification vtable, in ThreadedBroadcastNotification 0x%llx:\n", (u64)w->broadcast_vm);
        printf("  vtable_dtor_slot=%u vtable_type_name_slot=%u vtable_serialize_slot=%u\n", l->vtable_dtor_slot,
               l->vtable_type_name_slot, l->vtable_serialize_slot);
    }
    const NativeBuildCheckLoc *n = &ctx->native_build_check;
    if (n->failure) return;
    printf("The build check's guard, in its caller (the hook calls these):\n");
    printf("  os_type imports %s, os_compat imports %s\n", stub_name(slice, slice_size, n->os_type_vm),
           stub_name(slice, slice_size, n->os_compat_vm));
}

static bool load_anchors(const char *path, AnchorDB *db) {
    char err[192];
    bool ok = anchor_db_read_file(path, db, err, sizeof(err));
    if (!ok) fprintf(stderr, "error: anchor file '%s': %s\n", path, err);
    return ok;
}

/* Maps the arm64 slice of a Mach-O file; the mapping stays for the life of the tool. slice_out (if non-NULL) gets the
 * slice's bytes. */
static bool map_image(const char *path, MachoImage *out, const uint8_t **slice_out, size_t *slice_size_out) {
    int fd = open(path, O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd, &st) != 0 || st.st_size <= 0) {
        if (fd >= 0) close(fd);
        fprintf(stderr, "error: cannot open '%s'\n", path);
        return false;
    }
    size_t size = (size_t)st.st_size;
    void *file = mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    const uint8_t *slice = NULL;
    size_t slice_size = 0;
    if (file == MAP_FAILED || !arm64_slice(file, size, &slice, &slice_size) ||
        !macho_image_from_file(slice, slice_size, out)) {
        fprintf(stderr, "error: no arm64 Mach-O with __text and __cstring in '%s'\n", path);
        return false;
    }
    if (slice_out) *slice_out = slice;
    if (slice_size_out) *slice_size_out = slice_size;
    return true;
}

/* Prints "steamclient_uuid: OK" when the probed binary is the one the anchor file records. */
static bool check_uuid(const AnchorDB *db, const uint8_t *slice, size_t slice_size) {
    MachoUuid uuid;
    if (!macho_uuid_from_header((const struct mach_header_64 *)(const void *)slice, slice_size, &uuid)) {
        return print_result("steamclient_uuid", "the binary has no LC_UUID");
    }
    if (macho_uuid_equal(&uuid, &db->steamclient_uuid)) return print_result("steamclient_uuid", NULL);
    char text[MACHO_UUID_TEXT_BYTES], reason[64];
    macho_uuid_format(&uuid, text);
    snprintf(reason, sizeof(reason), "the binary is %s", text);
    return print_result("steamclient_uuid", reason);
}

/* steamservice.dylib sits next to steamclient.dylib in the same Steam build. */
static bool probe_steamservice(const char *steamclient_path, const AnchorDB *db) {
    char path[1024];
    snprintf(path, sizeof(path), "%s", steamclient_path);
    char *slash = strrchr(path, '/');
    snprintf(slash ? slash + 1 : path, sizeof(path) - (size_t)(slash ? slash + 1 - path : 0), "steamservice.dylib");
    MachoImage svc;
    if (!map_image(path, &svc, NULL, NULL)) return false;
    CegServicecallLoc loc;
    const char *failure = steamservice_locate_ceg_servicecall(&svc, &db->ceg_servicecall, &loc);
    if (!print_result("ceg_servicecall (steamservice.dylib)", failure)) return false;
    printf("  AddModule=0x%llx CallFunction=0x%llx allocator=0x%llx ThreadProcess=0x%llx\n", (u64)loc.add_vm,
           (u64)loc.call_vm, (u64)loc.allocator_vm, (u64)loc.work_vm);
    printf("  not verifiable: unverified_layout.result_failed=%u (Steam for Linux's result when steamservice.exe "
           "fails)\n",
           db->ceg_servicecall.unverified_layout.result_failed);
    return true;
}

/* Prints "webpatch: OK" when every anchor string has a gate in some script of steamui_dir. A directory that cannot be
 * read or holds no script is an error of the probe's input, not a missing anchor. */
static bool probe_webpatch(const char *steamui_dir, const AnchorDB *db) {
    SteamuiCheck check;
    if (!steamui_check_dir(steamui_dir, db, &check) || check.scripts == 0) {
        fprintf(stderr, "error: cannot read the scripts of '%s'\n", steamui_dir);
        return false;
    }
    if (steamui_check_passed(&check, db)) {
        print_result("webpatch", NULL);
        printf("  %zu anchors patched in %zu scripts\n", db->webpatch_anchor_count, check.scripts);
        return true;
    }
    for (size_t a = 0; a < db->webpatch_anchor_count; a++) {
        uint32_t bit = (uint32_t)1U << a;
        if (check.patched & bit) continue;
        char reason[ANCHOR_STR_MAX + 64];
        snprintf(reason, sizeof(reason), "%s %s", (check.seen & bit) ? "no gate before" : "no script holds",
                 db->webpatch_anchors[a]);
        print_result("webpatch", reason);
    }
    return false;
}

int main(int argc, char **argv) {
    if (argc != 3 && argc != 4) {
        fprintf(stderr, "usage: %s <steamclient.dylib> <anchor file to start from> [<steamui directory>]\n", argv[0]);
        return 2;
    }
    AnchorDB db;
    if (!load_anchors(argv[2], &db)) return 1;
    MachoImage steamclient;
    const uint8_t *slice = NULL;
    size_t slice_size = 0;
    if (!map_image(argv[1], &steamclient, &slice, &slice_size)) return 1;
    bool uuid_matches = check_uuid(&db, slice, slice_size);
    SteamclientCtx ctx;
    steamclient_locate_all(&steamclient, &db, &ctx);
    print_verified(&db, &ctx);
    print_unverified(&db, &ctx, slice, slice_size);
    bool service_located = probe_steamservice(argv[1], &db);
    bool webpatch_found = argc < 4 || probe_webpatch(argv[3], &db);
    bool located = !ctx.compat_enable.failure && !ctx.oslist_override.failure && !ctx.compat_webui.failure &&
                   !ctx.terminate.failure && !ctx.ceg_extract.failure && !ctx.native_build_check.failure &&
                   service_located && webpatch_found && uuid_matches;
    return located ? 0 : 1;
}
