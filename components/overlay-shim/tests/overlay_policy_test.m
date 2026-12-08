#import "../metal3_trigger_state.h"
#import "../overlay_policy.h"
#import "../ptr_ring.h"
#import "gluon_test.h"
#import "macho_rebind.h"

#import <AppKit/NSEvent.h>
#import <Metal/MTLPixelFormat.h>
#import <mach-o/nlist.h>
#import <stddef.h>
#import <stdio.h>
#import <string.h>

static void test_format_supported(void) {
    GLUON_ASSERT(gluon_overlay_format_supported(MTLPixelFormatRGBA8Unorm));
    GLUON_ASSERT(gluon_overlay_format_supported(MTLPixelFormatBGRA8Unorm));
    GLUON_ASSERT(gluon_overlay_format_supported(MTLPixelFormatBGRA8Unorm_sRGB));
    GLUON_ASSERT(gluon_overlay_format_supported(MTLPixelFormatRGB10A2Unorm));
    GLUON_ASSERT(gluon_overlay_format_supported(MTLPixelFormatBGR10A2Unorm));
    GLUON_ASSERT(gluon_overlay_format_supported(MTLPixelFormatRGBA16Float));

    GLUON_ASSERT(!gluon_overlay_format_supported(0));
    GLUON_ASSERT(!gluon_overlay_format_supported(1));
    GLUON_ASSERT(!gluon_overlay_format_supported(71));
    GLUON_ASSERT(!gluon_overlay_format_supported(82));
    GLUON_ASSERT(!gluon_overlay_format_supported(91));
    GLUON_ASSERT(!gluon_overlay_format_supported(95));
    GLUON_ASSERT(!gluon_overlay_format_supported(114));
    GLUON_ASSERT(!gluon_overlay_format_supported(116));
    GLUON_ASSERT(!gluon_overlay_format_supported(255));
}

static void test_is_overlay_shader(void) {
    GLUON_ASSERT(gluon_overlay_is_overlay_shader("steamoverlay_vs"));
    GLUON_ASSERT(gluon_overlay_is_overlay_shader("steamoverlay_update_ps"));
    GLUON_ASSERT(gluon_overlay_is_overlay_shader("steamoverlay_update_ps_hdr10"));

    GLUON_ASSERT(!gluon_overlay_is_overlay_shader(NULL));
    GLUON_ASSERT(!gluon_overlay_is_overlay_shader(""));
    GLUON_ASSERT(!gluon_overlay_is_overlay_shader("steamoverlay"));
    GLUON_ASSERT(!gluon_overlay_is_overlay_shader("game_ps"));
}

static void test_select_pipeline_variant(void) {
    GLUON_ASSERT(gluon_overlay_select_pipeline_variant(MTLPixelFormatBGRA8Unorm, MTLPixelFormatRGBA16Float, false) ==
                 GLUON_PIPELINE_PASSTHROUGH);
    GLUON_ASSERT(gluon_overlay_select_pipeline_variant(MTLPixelFormatBGRA8Unorm, MTLPixelFormatBGRA8Unorm, true) ==
                 GLUON_PIPELINE_PASSTHROUGH);
    GLUON_ASSERT(gluon_overlay_select_pipeline_variant(MTLPixelFormatBGRA8Unorm, 999, true) ==
                 GLUON_PIPELINE_PASSTHROUGH);

    GLUON_ASSERT(gluon_overlay_select_pipeline_variant(MTLPixelFormatBGRA8Unorm, MTLPixelFormatRGBA8Unorm, true) ==
                 GLUON_PIPELINE_SUBSTITUTE);
    GLUON_ASSERT(gluon_overlay_select_pipeline_variant(MTLPixelFormatBGRA8Unorm, MTLPixelFormatBGRA8Unorm_sRGB, true) ==
                 GLUON_PIPELINE_SUBSTITUTE);
    GLUON_ASSERT(gluon_overlay_select_pipeline_variant(MTLPixelFormatBGRA8Unorm, MTLPixelFormatRGB10A2Unorm, true) ==
                 GLUON_PIPELINE_SUBSTITUTE);
    GLUON_ASSERT(gluon_overlay_select_pipeline_variant(MTLPixelFormatBGRA8Unorm, MTLPixelFormatBGR10A2Unorm, true) ==
                 GLUON_PIPELINE_SUBSTITUTE);
    GLUON_ASSERT(gluon_overlay_select_pipeline_variant(MTLPixelFormatBGRA8Unorm, MTLPixelFormatRGBA16Float, true) ==
                 GLUON_PIPELINE_SUBSTITUTE);
}

static void test_shader_for_format(void) {
    const char *s1 = gluon_overlay_shader_for_format(MTLPixelFormatBGRA8Unorm_sRGB, "steamoverlay_update_ps");
    GLUON_ASSERT(s1 != NULL && strcmp(s1, "steamoverlay_update_ps_hdr10") == 0);

    const char *s2 = gluon_overlay_shader_for_format(MTLPixelFormatRGBA16Float, "steamoverlay_update_ps");
    GLUON_ASSERT(s2 != NULL && strcmp(s2, "steamoverlay_update_ps_hdr10") == 0);

    GLUON_ASSERT(gluon_overlay_shader_for_format(MTLPixelFormatRGBA8Unorm, "steamoverlay_update_ps") == NULL);
    GLUON_ASSERT(gluon_overlay_shader_for_format(MTLPixelFormatBGRA8Unorm, "steamoverlay_update_ps") == NULL);
    GLUON_ASSERT(gluon_overlay_shader_for_format(MTLPixelFormatRGB10A2Unorm, "steamoverlay_update_ps") == NULL);
    GLUON_ASSERT(gluon_overlay_shader_for_format(MTLPixelFormatBGR10A2Unorm, "steamoverlay_update_ps") == NULL);
    GLUON_ASSERT(gluon_overlay_shader_for_format(MTLPixelFormatRGBA16Float, "steamoverlay_update_ps_hdr10_pq") == NULL);
    GLUON_ASSERT(gluon_overlay_shader_for_format(MTLPixelFormatRGBA16Float, NULL) == NULL);
}

static void test_should_block_event(void) {
    static const uint32_t blocked_types[] = {
        NSEventTypeLeftMouseDown,    NSEventTypeRightMouseDown,    NSEventTypeMouseMoved,
        NSEventTypeLeftMouseDragged, NSEventTypeRightMouseDragged, NSEventTypeKeyDown,
        NSEventTypeScrollWheel,      NSEventTypeOtherMouseDown,    NSEventTypeOtherMouseDragged,
    };
    /* Releases and modifier changes pass, so nothing held when the overlay opens stays stuck. */
    static const uint32_t allowed_types[] = {
        NSEventTypeLeftMouseUp, NSEventTypeRightMouseUp, NSEventTypeMouseEntered, NSEventTypeMouseExited,
        NSEventTypeKeyUp,       NSEventTypeFlagsChanged, NSEventTypeOtherMouseUp, NSEventTypeAppKitDefined,
    };

    for (size_t i = 0; i < sizeof(blocked_types) / sizeof(blocked_types[0]); i++) {
        GLUON_ASSERT(!gluon_overlay_should_block_event(0, blocked_types[i]));
        GLUON_ASSERT(gluon_overlay_should_block_event(1, blocked_types[i]));
        GLUON_ASSERT(gluon_overlay_should_block_event(-1, blocked_types[i]));
    }
    for (size_t i = 0; i < sizeof(allowed_types) / sizeof(allowed_types[0]); i++) {
        GLUON_ASSERT(!gluon_overlay_should_block_event(0, allowed_types[i]));
        GLUON_ASSERT(!gluon_overlay_should_block_event(1, allowed_types[i]));
    }
}

static void test_ptr_ring_eviction_on_full(void) {
    GluonPtrRingEntry storage[3];
    GluonPtrRing ring;
    gluon_ptr_ring_init(&ring, storage, 3);

    int a = 1, b = 2, c = 3, d = 4;
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&ring, &a, 10, 100));
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&ring, &b, 20, 200));
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&ring, &a, 11, 250)); /* update existing, no eviction */
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&ring, &c, 30, 300));
    GLUON_ASSERT(gluon_ptr_ring_upsert(&ring, &d, 40, 400)); /* ring full -> evicts oldest slot (&a) */

    uint64_t val = 0;
    GLUON_ASSERT(!gluon_ptr_ring_lookup(&ring, &a, &val));
    GLUON_ASSERT(gluon_ptr_ring_lookup(&ring, &b, &val) && val == 20);
    GLUON_ASSERT(gluon_ptr_ring_lookup(&ring, &d, &val) && val == 40);
}

static void test_ptr_ring_ttl_consume(void) {
    GluonPtrRingEntry storage[3];
    GluonPtrRing ring;
    gluon_ptr_ring_init(&ring, storage, 3);

    int b = 2, d = 4;
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&ring, &b, 20, 200));
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&ring, &d, 40, 400));

    uint64_t val = 0;
    GLUON_ASSERT(!gluon_ptr_ring_consume(&ring, &b, 750, 500, &val));             /* 750 - 200 = 550 > 500 -> evicted */
    GLUON_ASSERT(gluon_ptr_ring_consume(&ring, &d, 800, 500, &val) && val == 40); /* 800 - 400 = 400 <= 500 -> kept */
    GLUON_ASSERT(!gluon_ptr_ring_lookup(&ring, &d, &val));                        /* consumed */
}

static void test_ptr_ring_zero_evictions_on_reuse(void) {
    GluonPtrRingEntry enc_storage[64];
    GluonPtrRing enc_ring;
    gluon_ptr_ring_init(&enc_ring, enc_storage, 64);
    int enc_tokens[200];
    uint64_t val = 0;
    for (int i = 0; i < 200; i++) {
        enc_tokens[i] = i;
        GLUON_ASSERT(!gluon_ptr_ring_upsert(&enc_ring, &enc_tokens[i], 80, 0));
        GLUON_ASSERT(gluon_ptr_ring_lookup(&enc_ring, &enc_tokens[i], &val) && val == 80);
        GLUON_ASSERT(gluon_ptr_ring_consume(&enc_ring, &enc_tokens[i], 0, 0, NULL));
    }
    GLUON_ASSERT(enc_ring.count == 0);
}

static void test_ptr_ring_long_lived_entry_preserved(void) {
    GluonPtrRingEntry enc_storage[64];
    GluonPtrRing enc_ring;
    gluon_ptr_ring_init(&enc_ring, enc_storage, 64);
    int long_lived = 999;
    uint64_t val = 0;
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&enc_ring, &long_lived, MTLPixelFormatRGBA16Float, 0));
    for (int i = 0; i < 150; i++) {
        int tmp = i;
        GLUON_ASSERT(!gluon_ptr_ring_upsert(&enc_ring, &tmp, 80, 0));
        GLUON_ASSERT(gluon_ptr_ring_consume(&enc_ring, &tmp, 0, 0, &val) && val == 80);
    }
    GLUON_ASSERT(gluon_ptr_ring_lookup(&enc_ring, &long_lived, &val) && val == 115);
    GLUON_ASSERT(enc_ring.count == 1);
}

static void test_metal3_state_skip_conditions(void) {
    GluonMetal3State s = GLUON_METAL3_IDLE;
    GLUON_ASSERT(gluon_metal3_state_begin(&s, false, false, false, true) == GLUON_METAL3_ACTION_NOOP);
    GLUON_ASSERT(s == GLUON_METAL3_SKIPPED_UNAVAILABLE);

    s = GLUON_METAL3_IDLE;
    GLUON_ASSERT(gluon_metal3_state_begin(&s, true, true, false, true) == GLUON_METAL3_ACTION_NOOP);
    GLUON_ASSERT(s == GLUON_METAL3_SKIPPED_OPENGL);

    s = GLUON_METAL3_IDLE;
    GLUON_ASSERT(gluon_metal3_state_begin(&s, true, false, true, true) == GLUON_METAL3_ACTION_NOOP);
    GLUON_ASSERT(s == GLUON_METAL3_SKIPPED_PRESENT);

    s = GLUON_METAL3_IDLE;
    GLUON_ASSERT(gluon_metal3_state_begin(&s, true, false, false, false) == GLUON_METAL3_ACTION_NOOP);
    GLUON_ASSERT(s == GLUON_METAL3_SKIPPED_UNAVAILABLE);
}

static void test_metal3_state_reentrant_and_finish(void) {
    GluonMetal3State s = GLUON_METAL3_IDLE;
    GLUON_ASSERT(gluon_metal3_state_begin(&s, true, false, false, true) == GLUON_METAL3_ACTION_RUN_TRIGGER);
    GLUON_ASSERT(s == GLUON_METAL3_IN_PROGRESS);
    GLUON_ASSERT(gluon_metal3_state_begin(&s, true, false, false, true) == GLUON_METAL3_ACTION_NOOP);
    GLUON_ASSERT(s == GLUON_METAL3_IN_PROGRESS);

    s = GLUON_METAL3_IDLE;
    gluon_metal3_state_finish(&s, false);
    GLUON_ASSERT(s == GLUON_METAL3_IDLE);

    s = GLUON_METAL3_IDLE;
    GLUON_ASSERT(gluon_metal3_state_begin(&s, true, false, false, true) == GLUON_METAL3_ACTION_RUN_TRIGGER);
    gluon_metal3_state_finish(&s, false);
    GLUON_ASSERT(s == GLUON_METAL3_SKIPPED_UNAVAILABLE);

    s = GLUON_METAL3_IDLE;
    GLUON_ASSERT(gluon_metal3_state_begin(&s, true, false, false, true) == GLUON_METAL3_ACTION_RUN_TRIGGER);
    gluon_metal3_state_finish(&s, true);
    GLUON_ASSERT(s == GLUON_METAL3_TRIGGERED);
    GLUON_ASSERT(gluon_metal3_state_begin(&s, true, false, false, true) == GLUON_METAL3_ACTION_NOOP);
}

static void test_metal3_classify_hook(void) {
    GLUON_ASSERT(gluon_metal3_classify_hook(false, false) == GLUON_METAL3_HOOK_NONE);
    GLUON_ASSERT(gluon_metal3_classify_hook(false, true) == GLUON_METAL3_HOOK_NONE);
    GLUON_ASSERT(gluon_metal3_classify_hook(true, true) == GLUON_METAL3_HOOK_EXCHANGED);
    GLUON_ASSERT(gluon_metal3_classify_hook(true, false) == GLUON_METAL3_HOOK_REPLACED);
}

static void test_metal3_resolve_dispatch(void) {
    GLUON_ASSERT(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_EXCHANGED, true, true) ==
                 GLUON_METAL3_FORWARD_TO_STEAM);
    GLUON_ASSERT(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_EXCHANGED, false, true) ==
                 GLUON_METAL3_FORWARD_TO_STEAM);
    GLUON_ASSERT(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_EXCHANGED, true, false) == GLUON_METAL3_CALL_ORIGINAL);
    GLUON_ASSERT(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_EXCHANGED, false, false) ==
                 GLUON_METAL3_CALL_ORIGINAL);

    GLUON_ASSERT(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_REPLACED, true, true) ==
                 GLUON_METAL3_FORWARD_TO_STEAM);
    GLUON_ASSERT(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_REPLACED, false, true) == GLUON_METAL3_CALL_ORIGINAL);
    GLUON_ASSERT(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_REPLACED, false, false) == GLUON_METAL3_CALL_ORIGINAL);

    GLUON_ASSERT(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_NONE, true, true) == GLUON_METAL3_CALL_ORIGINAL);
    GLUON_ASSERT(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_NONE, false, true) == GLUON_METAL3_CALL_ORIGINAL);
}

static void test_macho_rebind(void) {
    typedef struct {
        struct mach_header_64 mh;
        struct segment_command_64 data_seg;
        struct section_64 lazy_sec;
        struct segment_command_64 link_seg;
        struct symtab_command symtab;
        struct dysymtab_command dysymtab;
    } SyntheticHeader;

    void *orig_target = (void *)0x1111;
    void *untouched_target = (void *)0x2222;
    void *replacement_target = (void *)0x3333;
    void *got_slots[4] = {orig_target, untouched_target, orig_target, orig_target};

    const char strs[] = "\0_CGLFlushDrawable\0_other_sym\0";
    struct nlist_64 syms[2];
    memset(syms, 0, sizeof(syms));
    syms[0].n_un.n_strx = 1;
    syms[1].n_un.n_strx = 19;
    uint32_t ind[4] = {0, 1, INDIRECT_SYMBOL_LOCAL, 999 /* out of bounds */};

    struct {
        struct nlist_64 syms[2];
        uint32_t ind[4];
        char strs[sizeof(strs)];
    } linkedit;
    memcpy(linkedit.syms, syms, sizeof(syms));
    memcpy(linkedit.ind, ind, sizeof(ind));
    memcpy(linkedit.strs, strs, sizeof(strs));

    SyntheticHeader hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.mh.magic = MH_MAGIC_64;
    hdr.mh.ncmds = 4;
    hdr.mh.sizeofcmds = sizeof(hdr) - sizeof(hdr.mh);

    hdr.data_seg.cmd = LC_SEGMENT_64;
    hdr.data_seg.cmdsize = sizeof(hdr.data_seg) + sizeof(hdr.lazy_sec);
    snprintf(hdr.data_seg.segname, sizeof(hdr.data_seg.segname), "__DATA");
    hdr.data_seg.nsects = 1;
    hdr.lazy_sec.flags = S_LAZY_SYMBOL_POINTERS;
    hdr.lazy_sec.addr = (uint64_t)(uintptr_t)got_slots;
    hdr.lazy_sec.size = sizeof(got_slots);
    hdr.lazy_sec.reserved1 = 0;

    hdr.link_seg.cmd = LC_SEGMENT_64;
    hdr.link_seg.cmdsize = sizeof(hdr.link_seg);
    snprintf(hdr.link_seg.segname, sizeof(hdr.link_seg.segname), "__LINKEDIT");
    hdr.link_seg.vmaddr = (uint64_t)(uintptr_t)&linkedit;
    hdr.link_seg.fileoff = 0;

    hdr.symtab.cmd = LC_SYMTAB;
    hdr.symtab.cmdsize = sizeof(hdr.symtab);
    hdr.symtab.symoff = (uint32_t)offsetof(typeof(linkedit), syms);
    hdr.symtab.nsyms = 2;
    hdr.symtab.stroff = (uint32_t)offsetof(typeof(linkedit), strs);
    hdr.symtab.strsize = sizeof(strs);

    hdr.dysymtab.cmd = LC_DYSYMTAB;
    hdr.dysymtab.cmdsize = sizeof(hdr.dysymtab);
    hdr.dysymtab.indirectsymoff = (uint32_t)offsetof(typeof(linkedit), ind);
    hdr.dysymtab.nindirectsyms = 4;

    const GluonRebinding rebindings[] = {{"CGLFlushDrawable", replacement_target}};
    size_t rebound = gluon_macho_rebind(&hdr.mh, 0, rebindings, 1);
    GLUON_ASSERT(rebound == 1);
    GLUON_ASSERT(got_slots[0] == replacement_target);
    GLUON_ASSERT(got_slots[1] == untouched_target);
    GLUON_ASSERT(got_slots[2] == orig_target);
    GLUON_ASSERT(got_slots[3] == orig_target);
}

int main(void) {
    GLUON_RUN_TEST(test_format_supported);
    GLUON_RUN_TEST(test_is_overlay_shader);
    GLUON_RUN_TEST(test_select_pipeline_variant);
    GLUON_RUN_TEST(test_shader_for_format);
    GLUON_RUN_TEST(test_should_block_event);
    GLUON_RUN_TEST(test_ptr_ring_eviction_on_full);
    GLUON_RUN_TEST(test_ptr_ring_ttl_consume);
    GLUON_RUN_TEST(test_ptr_ring_zero_evictions_on_reuse);
    GLUON_RUN_TEST(test_ptr_ring_long_lived_entry_preserved);
    GLUON_RUN_TEST(test_metal3_state_skip_conditions);
    GLUON_RUN_TEST(test_metal3_state_reentrant_and_finish);
    GLUON_RUN_TEST(test_metal3_classify_hook);
    GLUON_RUN_TEST(test_metal3_resolve_dispatch);
    GLUON_RUN_TEST(test_macho_rebind);
    printf("overlay_policy_test: %d passed\n", g_gluon_tests_run);
    return 0;
}
