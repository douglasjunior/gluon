#include "../class_hook_table.h"
#include "../interpose.h"
#include "../metal3_trigger_state.h"
#include "../overlay_policy.h"
#include "../ptr_ring.h"

#include <assert.h>
#include <mach-o/nlist.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>

static void test_format_supported(void)
{
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_RGBA8_UNORM));
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_BGRA8_UNORM));
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_BGRA8_UNORM_SRGB));
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_RGB10A2_UNORM));
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_BGR10A2_UNORM));
    assert(gluon_overlay_format_supported(GLUON_PIXEL_FORMAT_RGBA16_FLOAT));

    assert(!gluon_overlay_format_supported(0));
    assert(!gluon_overlay_format_supported(1));
    assert(!gluon_overlay_format_supported(71));
    assert(!gluon_overlay_format_supported(82));
    assert(!gluon_overlay_format_supported(91));
    assert(!gluon_overlay_format_supported(95));
    assert(!gluon_overlay_format_supported(114));
    assert(!gluon_overlay_format_supported(116));
    assert(!gluon_overlay_format_supported(255));
}

static void test_is_overlay_shader(void)
{
    assert(gluon_overlay_is_overlay_shader("steamoverlay_vs"));
    assert(gluon_overlay_is_overlay_shader("steamoverlay_update_ps"));
    assert(gluon_overlay_is_overlay_shader("steamoverlay_update_ps_hdr10"));

    assert(!gluon_overlay_is_overlay_shader(NULL));
    assert(!gluon_overlay_is_overlay_shader(""));
    assert(!gluon_overlay_is_overlay_shader("steamoverlay"));
    assert(!gluon_overlay_is_overlay_shader("game_ps"));
}

static void test_select_pipeline_variant(void)
{
    assert(gluon_overlay_select_pipeline_variant(80, 115, false) == GLUON_PIPELINE_PASSTHROUGH);
    assert(gluon_overlay_select_pipeline_variant(80, 80, true) == GLUON_PIPELINE_PASSTHROUGH);
    assert(gluon_overlay_select_pipeline_variant(80, 999, true) == GLUON_PIPELINE_PASSTHROUGH);

    assert(gluon_overlay_select_pipeline_variant(80, 70, true) == GLUON_PIPELINE_SUBSTITUTE);
    assert(gluon_overlay_select_pipeline_variant(80, 81, true) == GLUON_PIPELINE_SUBSTITUTE);
    assert(gluon_overlay_select_pipeline_variant(80, 90, true) == GLUON_PIPELINE_SUBSTITUTE);
    assert(gluon_overlay_select_pipeline_variant(80, 94, true) == GLUON_PIPELINE_SUBSTITUTE);
    assert(gluon_overlay_select_pipeline_variant(80, 115, true) == GLUON_PIPELINE_SUBSTITUTE);
}

static void test_shader_for_format(void)
{
    const char *s1 = gluon_overlay_shader_for_format(81, "steamoverlay_update_ps");
    assert(s1 != NULL && strcmp(s1, "steamoverlay_update_ps_hdr10") == 0);

    const char *s2 = gluon_overlay_shader_for_format(115, "steamoverlay_update_ps");
    assert(s2 != NULL && strcmp(s2, "steamoverlay_update_ps_hdr10") == 0);

    assert(gluon_overlay_shader_for_format(70, "steamoverlay_update_ps") == NULL);
    assert(gluon_overlay_shader_for_format(80, "steamoverlay_update_ps") == NULL);
    assert(gluon_overlay_shader_for_format(90, "steamoverlay_update_ps") == NULL);
    assert(gluon_overlay_shader_for_format(94, "steamoverlay_update_ps") == NULL);
    assert(gluon_overlay_shader_for_format(115, "steamoverlay_update_ps_hdr10_pq") == NULL);
    assert(gluon_overlay_shader_for_format(115, NULL) == NULL);
}

static void test_should_block_event(void)
{
    static const uint32_t blocked_types[] = { 1, 3, 5, 6, 7, 10, 22, 25, 27 };
    static const uint32_t allowed_types[] = { 0, 2, 4, 8, 9, 11, 12, 13, 14, 15, 16, 17, 26, 40 };

    for (size_t i = 0; i < sizeof(blocked_types) / sizeof(blocked_types[0]); i++) {
        assert(!gluon_overlay_should_block_event(0, blocked_types[i]));
        assert(gluon_overlay_should_block_event(1, blocked_types[i]));
        assert(gluon_overlay_should_block_event(-1, blocked_types[i]));
    }
    for (size_t i = 0; i < sizeof(allowed_types) / sizeof(allowed_types[0]); i++) {
        assert(!gluon_overlay_should_block_event(0, allowed_types[i]));
        assert(!gluon_overlay_should_block_event(1, allowed_types[i]));
    }
}

static void test_should_trigger_metal3(void)
{
    assert(gluon_overlay_should_trigger_metal3(false, false));
    assert(!gluon_overlay_should_trigger_metal3(true, false));
    assert(!gluon_overlay_should_trigger_metal3(false, true));
    assert(!gluon_overlay_should_trigger_metal3(true, true));
}

static void test_ptr_ring(void)
{
    GluonPtrRingEntry storage[3];
    GluonPtrRing ring;
    gluon_ptr_ring_init(&ring, storage, 3);

    int a = 1, b = 2, c = 3, d = 4;
    assert(!gluon_ptr_ring_upsert(&ring, &a, 10, 100));
    assert(!gluon_ptr_ring_upsert(&ring, &b, 20, 200));
    assert(!gluon_ptr_ring_upsert(&ring, &a, 11, 250)); /* update existing, no eviction */
    assert(!gluon_ptr_ring_upsert(&ring, &c, 30, 300));
    assert(gluon_ptr_ring_upsert(&ring, &d, 40, 400));  /* ring full -> evicts oldest slot (&a) */

    uint64_t val = 0;
    assert(!gluon_ptr_ring_lookup(&ring, &a, &val));
    assert(gluon_ptr_ring_lookup(&ring, &b, &val) && val == 20);
    assert(gluon_ptr_ring_lookup(&ring, &d, &val) && val == 40);

    /* TTL eviction and consume */
    assert(!gluon_ptr_ring_consume(&ring, &b, 750, 500, &val)); /* 750 - 200 = 550 > 500 -> evicted */
    assert(gluon_ptr_ring_consume(&ring, &d, 800, 500, &val) && val == 40); /* 800 - 400 = 400 <= 500 -> kept */
    assert(!gluon_ptr_ring_lookup(&ring, &d, &val)); /* consumed */

    /* C2: 200 sequential encoder upsert -> lookup -> endEncoding consume cycles must produce zero evictions. */
    GluonPtrRingEntry enc_storage[64];
    GluonPtrRing enc_ring;
    gluon_ptr_ring_init(&enc_ring, enc_storage, 64);
    int enc_tokens[200];
    for (int i = 0; i < 200; i++) {
        enc_tokens[i] = i;
        assert(!gluon_ptr_ring_upsert(&enc_ring, &enc_tokens[i], 80, 0));
        assert(gluon_ptr_ring_lookup(&enc_ring, &enc_tokens[i], &val) && val == 80);
        assert(gluon_ptr_ring_consume(&enc_ring, &enc_tokens[i], 0, 0, NULL));
    }
    assert(enc_ring.count == 0);

    /* Item 3: long-lived entry at slot 0 + repeated short-lived upsert/consume cycles -> 0 evictions. */
    int long_lived = 999;
    assert(!gluon_ptr_ring_upsert(&enc_ring, &long_lived, 115, 0));
    for (int i = 0; i < 150; i++) {
        int tmp = i;
        assert(!gluon_ptr_ring_upsert(&enc_ring, &tmp, 80, 0));
        assert(gluon_ptr_ring_consume(&enc_ring, &tmp, 0, 0, &val) && val == 80);
    }
    assert(gluon_ptr_ring_lookup(&enc_ring, &long_lived, &val) && val == 115);
    assert(enc_ring.count == 1);
}

static void test_class_hook_table(void)
{
    GluonClassHookEntry storage[2];
    GluonClassHookTable table;
    gluon_class_hook_table_init(&table, storage, 2);

    int cls1 = 1, cls2 = 2, cls3 = 3;
    bool overflow = false;
    GluonClassHookEntry *e1 = gluon_class_hook_insert(&table, &cls1, &overflow);
    assert(e1 != NULL && !overflow);
    atomic_store_explicit(&e1->orig_imps[0], (uintptr_t)0x1234, memory_order_release);
    assert(gluon_class_hook_insert(&table, &cls1, &overflow) == e1 && !overflow);
    assert(gluon_class_hook_insert(&table, &cls2, &overflow) != NULL && !overflow);
    assert(gluon_class_hook_insert(&table, &cls3, &overflow) == NULL && overflow);
    assert(atomic_load_explicit(&gluon_class_hook_find_exact(&table, &cls1)->orig_imps[0],
                                memory_order_acquire) == (uintptr_t)0x1234);
}

static void test_metal3_trigger_state(void)
{
    GluonMetal3State s = GLUON_METAL3_IDLE;
    assert(gluon_metal3_state_begin(&s, false, false, false, true) == GLUON_METAL3_ACTION_NOOP);
    assert(s == GLUON_METAL3_SKIPPED_UNAVAILABLE);

    s = GLUON_METAL3_IDLE;
    assert(gluon_metal3_state_begin(&s, true, true, false, true) == GLUON_METAL3_ACTION_NOOP);
    assert(s == GLUON_METAL3_SKIPPED_OPENGL);

    s = GLUON_METAL3_IDLE;
    assert(gluon_metal3_state_begin(&s, true, false, true, true) == GLUON_METAL3_ACTION_NOOP);
    assert(s == GLUON_METAL3_SKIPPED_PRESENT);

    s = GLUON_METAL3_IDLE;
    assert(gluon_metal3_state_begin(&s, true, false, false, false) == GLUON_METAL3_ACTION_NOOP);
    assert(s == GLUON_METAL3_SKIPPED_UNAVAILABLE);

    s = GLUON_METAL3_IDLE;
    assert(gluon_metal3_state_begin(&s, true, false, false, true) == GLUON_METAL3_ACTION_RUN_TRIGGER);
    assert(s == GLUON_METAL3_IN_PROGRESS);
    /* Re-entrant call while IN_PROGRESS must be NOOP. */
    assert(gluon_metal3_state_begin(&s, true, false, false, true) == GLUON_METAL3_ACTION_NOOP);
    assert(s == GLUON_METAL3_IN_PROGRESS);
    /* finish() when not IN_PROGRESS must be a no-op. */
    s = GLUON_METAL3_IDLE;
    gluon_metal3_state_finish(&s, false);
    assert(s == GLUON_METAL3_IDLE);

    s = GLUON_METAL3_IDLE;
    assert(gluon_metal3_state_begin(&s, true, false, false, true) == GLUON_METAL3_ACTION_RUN_TRIGGER);
    gluon_metal3_state_finish(&s, false);
    assert(s == GLUON_METAL3_SKIPPED_UNAVAILABLE);

    s = GLUON_METAL3_IDLE;
    assert(gluon_metal3_state_begin(&s, true, false, false, true) == GLUON_METAL3_ACTION_RUN_TRIGGER);
    gluon_metal3_state_finish(&s, true);
    assert(s == GLUON_METAL3_TRIGGERED);
    assert(gluon_metal3_state_begin(&s, true, false, false, true) == GLUON_METAL3_ACTION_NOOP);

    assert(gluon_metal3_classify_hook(false, false) == GLUON_METAL3_HOOK_NONE);
    assert(gluon_metal3_classify_hook(false, true) == GLUON_METAL3_HOOK_NONE);
    assert(gluon_metal3_classify_hook(true, true) == GLUON_METAL3_HOOK_EXCHANGED);
    assert(gluon_metal3_classify_hook(true, false) == GLUON_METAL3_HOOK_REPLACED);

    /* EXCHANGED: triggering/normal call via presentDrawable: -> CALL_EXCHANGED; chained call via overlay sel -> CALL_ORIG. */
    assert(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_EXCHANGED, true, true) == GLUON_METAL3_CALL_EXCHANGED);
    assert(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_EXCHANGED, false, true) == GLUON_METAL3_CALL_EXCHANGED);
    assert(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_EXCHANGED, true, false) == GLUON_METAL3_CALL_ORIG);
    assert(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_EXCHANGED, false, false) == GLUON_METAL3_CALL_ORIG);

    /* REPLACED: only the single just_triggered call forwards to Steam's IMP; chained/subsequent calls -> CALL_ORIG. */
    assert(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_REPLACED, true, true) == GLUON_METAL3_CALL_EXCHANGED);
    assert(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_REPLACED, false, true) == GLUON_METAL3_CALL_ORIG);
    assert(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_REPLACED, false, false) == GLUON_METAL3_CALL_ORIG);

    /* NONE: always CALL_ORIG. */
    assert(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_NONE, true, true) == GLUON_METAL3_CALL_ORIG);
    assert(gluon_metal3_resolve_dispatch(GLUON_METAL3_HOOK_NONE, false, true) == GLUON_METAL3_CALL_ORIG);
}

static bool test_write_slot(void **slot, const void *value, void *ctx)
{
    (void)ctx;
    *slot = (void *)value;
    return true;
}

static void test_interpose_rebind(void)
{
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

    GluonInterposeEntry entries[1] = {{"CGLFlushDrawable", replacement_target}};
    size_t rebound = gluon_overlay_rebind_macho_image(&hdr.mh, 0, entries, 1, test_write_slot, NULL);
    assert(rebound == 1);
    assert(got_slots[0] == replacement_target);
    assert(got_slots[1] == untouched_target);
    assert(got_slots[2] == orig_target);
    assert(got_slots[3] == orig_target);
}

static void test_pipeline_tracking_state(void)
{
    _Atomic(int) st = GLUON_PIPELINE_TRACKING_INACTIVE;
    assert(!gluon_pipeline_tracking_is_active(&st));
    assert(!gluon_pipeline_tracking_is_active(NULL));
    assert(!gluon_pipeline_tracking_activate(NULL));

    assert(gluon_pipeline_tracking_activate(&st));
    assert(atomic_load(&st) == GLUON_PIPELINE_TRACKING_ACTIVE);
    assert(gluon_pipeline_tracking_is_active(&st));

    /* Subsequent overlay PSOs do not re-trigger the transition. */
    assert(!gluon_pipeline_tracking_activate(&st));
    assert(gluon_pipeline_tracking_is_active(&st));
}

int main(void)
{
    test_format_supported();
    test_is_overlay_shader();
    test_select_pipeline_variant();
    test_shader_for_format();
    test_should_block_event();
    test_should_trigger_metal3();
    test_ptr_ring();
    test_class_hook_table();
    test_metal3_trigger_state();
    test_interpose_rebind();
    test_pipeline_tracking_state();
    puts("overlay_policy_test: all assertions passed");
    return 0;
}
