#import "gluon_test.h"
#import "../class_hook_table.h"
#import "../metal3_trigger.h"
#import "../metal3_trigger_state.h"
#import "../metal4_bridge.h"
#import "../objc_hook.h"
#import "../overlay_limits.h"
#import "../overlay_policy.h"
#import "../ptr_ring.h"

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdio.h>
#import <string.h>
#import <unistd.h>

static int g_orig_present_calls = 0;
static int g_overlay_present_calls = 0;
static int g_base_hook_calls = 0;

/* --- Item 4: 3-level ObjC hierarchy (inherited & overridden methods) --- */

@interface FakeBase : NSObject
- (int)methodA;
- (int)methodB;
@end
@implementation FakeBase
- (int)methodA { return 10; }
- (int)methodB { return 20; }
@end

@interface FakeSub : FakeBase
@end
@implementation FakeSub
- (int)methodA { return [super methodA] + 1; }
@end

@interface FakeGrandSub : FakeSub
@end
@implementation FakeGrandSub
@end

@interface FakeBaseRev : NSObject
- (int)methodA;
- (int)methodB;
@end
@implementation FakeBaseRev
- (int)methodA { return 10; }
- (int)methodB { return 20; }
@end

@interface FakeSubRev : FakeBaseRev
@end
@implementation FakeSubRev
- (int)methodA { return [super methodA] + 1; }
@end

@interface FakeOverflowA : NSObject
- (int)methodA;
@end
@implementation FakeOverflowA
- (int)methodA { return 42; }
@end

@interface FakeOverflowB : NSObject
- (int)methodA;
@end
@implementation FakeOverflowB
- (int)methodA { return 77; }
@end

/* --- A (hooked) <- C (overrides setRenderPipelineState:/endEncoding, not hooked) <- B --- */

static int g_enc_c_set_pso_calls = 0;
static int g_enc_c_end_calls = 0;

@interface FakeEncA : NSObject
- (void)setRenderPipelineState:(id)pso;
- (void)endEncoding;
@end
@implementation FakeEncA
- (void)setRenderPipelineState:(id)pso { (void)pso; }
- (void)endEncoding {}
@end

@interface FakeEncC : FakeEncA
@end
@implementation FakeEncC
- (void)setRenderPipelineState:(id)pso
{
    g_enc_c_set_pso_calls++;
    [super setRenderPipelineState:pso];
}
- (void)endEncoding
{
    g_enc_c_end_calls++;
    [super endEncoding];
}
@end

@interface FakeEncB : FakeEncC
@end
@implementation FakeEncB
@end

@interface FakeRollbackTarget : NSObject
- (int)methodA;
@end
@implementation FakeRollbackTarget
- (int)methodA { return 55; }
@end

@interface FakePrepareTarget : NSObject
- (int)methodA;
- (int)methodB;
@end
@implementation FakePrepareTarget
- (int)methodA { return 66; }
- (int)methodB { return 77; }
@end

@interface FakeIncompleteDrawable : NSObject
- (void)present;
- (void)presentAtTime:(CFTimeInterval)time;
@end
@implementation FakeIncompleteDrawable
- (void)present {}
- (void)presentAtTime:(CFTimeInterval)time { (void)time; }
@end

@interface FakeCompleteDrawable : NSObject
- (void)present;
- (void)presentAtTime:(CFTimeInterval)time;
- (void)presentAfterMinimumDuration:(CFTimeInterval)duration;
@end
@implementation FakeCompleteDrawable
- (void)present {}
- (void)presentAtTime:(CFTimeInterval)time { (void)time; }
- (void)presentAfterMinimumDuration:(CFTimeInterval)duration { (void)duration; }
@end

static int g_prepare_make_a_calls = 0;
static int g_prepare_make_b_calls = 0;
static IMP g_prepare_orig_a = NULL;
static int g_other_swizzler_calls = 0;

static int other_swizzler_method_a(id self, SEL _cmd)
{
    g_other_swizzler_calls++;
    return ((int (*)(id, SEL))g_prepare_orig_a)(self, _cmd) + 1000;
}

static IMP make_prepare_hook_a(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    g_prepare_make_a_calls++;
    return imp_implementationWithBlock(^int(id self) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        return ((int (*)(id, SEL))orig)(self, sel) + 100;
    });
}

static IMP make_prepare_fail_b(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    (void)sel;
    (void)orig_slot;
    g_prepare_make_b_calls++;
    /* Verify spec 0 was NOT installed on FakePrepareTarget during preparation. */
    Method m = class_getInstanceMethod([FakePrepareTarget class], @selector(methodA));
    GLUON_ASSERT(method_getImplementation(m) == g_prepare_orig_a);
    /* Simulate another swizzler (e.g. Steam overlay) hooking methodA concurrently. */
    method_setImplementation(m, (IMP)other_swizzler_method_a);
    return NULL;
}

static IMP make_null_hook(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    (void)sel;
    (void)orig_slot;
    return NULL;
}

static GluonClassHookEntry g_hier_storage[GLUON_MAX_HOOKED_CLASSES];
static GluonClassHookTable g_hier_table;

static IMP make_hooked_method_a(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    return imp_implementationWithBlock(^int(id self) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        g_base_hook_calls++;
        return ((int (*)(id, SEL))orig)(self, sel) + 100;
    });
}

static IMP make_hooked_method_b(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    return imp_implementationWithBlock(^int(id self) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        g_base_hook_calls++;
        return ((int (*)(id, SEL))orig)(self, sel) + 200;
    });
}

static void hook_hierarchy_class(Class cls)
{
    const GluonObjcClassHookSpec specs[] = {
        {@selector(methodA), make_hooked_method_a, 0},
        {@selector(methodB), make_hooked_method_b, 1},
    };
    bool overflow = false;
    GLUON_ASSERT(gluon_objc_hook_class_slots_all(&g_hier_table, cls, specs, 2, &overflow));
    GLUON_ASSERT(!overflow);
}

static void test_objc_hook_hierarchy_top_down(void)
{
    gluon_class_hook_table_init(&g_hier_table, g_hier_storage, GLUON_MAX_HOOKED_CLASSES);
    g_base_hook_calls = 0;

    /* Hook Base -> Sub (overrides methodA calling [super methodA], inherits methodB) -> GrandSub. */
    hook_hierarchy_class([FakeBase class]);
    hook_hierarchy_class([FakeSub class]);
    hook_hierarchy_class([FakeGrandSub class]);

    FakeBase *base = [[FakeBase alloc] init];
    FakeSub *sub = [[FakeSub alloc] init];
    FakeGrandSub *grand = [[FakeGrandSub alloc] init];

    GLUON_ASSERT([base methodA] == 110);
    GLUON_ASSERT([base methodB] == 220);
    /* Sub.methodA -> hook(+100) -> Sub orig -> [super methodA] -> Base hook(+100) -> Base orig(10) = 211. */
    GLUON_ASSERT([sub methodA] == 211);
    GLUON_ASSERT([sub methodB] == 220);
    GLUON_ASSERT([grand methodA] == 211);
    GLUON_ASSERT([grand methodB] == 220);
    GLUON_ASSERT(g_base_hook_calls == 8);
}

static void test_objc_hook_hierarchy_bottom_up(void)
{
    gluon_class_hook_table_init(&g_hier_table, g_hier_storage, GLUON_MAX_HOOKED_CLASSES);
    g_base_hook_calls = 0;
    hook_hierarchy_class([FakeSubRev class]);
    hook_hierarchy_class([FakeBaseRev class]);

    FakeBaseRev *base_rev = [[FakeBaseRev alloc] init];
    FakeSubRev *sub_rev = [[FakeSubRev alloc] init];
    GLUON_ASSERT([base_rev methodA] == 110);
    GLUON_ASSERT([base_rev methodB] == 220);
    GLUON_ASSERT([sub_rev methodA] == 211);
    GLUON_ASSERT([sub_rev methodB] == 220);
    GLUON_ASSERT(g_base_hook_calls == 5);
}

static void test_objc_hook_table_overflow(void)
{
    GluonClassHookEntry small_storage[1];
    GluonClassHookTable small_table;
    gluon_class_hook_table_init(&small_table, small_storage, 1);
    bool overflow = false;
    const GluonObjcClassHookSpec ov_specs[] = {{@selector(methodA), make_hooked_method_a, 0}};
    GLUON_ASSERT(gluon_objc_hook_class_slots_all(&small_table, [FakeOverflowA class], ov_specs, 1, &overflow));
    GLUON_ASSERT(!overflow);
    GLUON_ASSERT(!gluon_objc_hook_class_slots_all(&small_table, [FakeOverflowB class], ov_specs, 1, &overflow));
    GLUON_ASSERT(overflow);
    FakeOverflowA *oa = [[FakeOverflowA alloc] init];
    FakeOverflowB *ob = [[FakeOverflowB alloc] init];
    GLUON_ASSERT([oa methodA] == 142);
    GLUON_ASSERT([ob methodA] == 77);
}

/* --- Encoder tracking activation + pre-activation pass-through --- */

static int g_enc_set_pso_calls = 0;
static int g_enc_end_calls = 0;
static id g_enc_last_pso = nil;

@interface FakeEncoder : NSObject
- (void)setRenderPipelineState:(id)pso;
- (void)endEncoding;
@end
@implementation FakeEncoder
- (void)setRenderPipelineState:(id)pso
{
    g_enc_set_pso_calls++;
    g_enc_last_pso = pso;
}
- (void)endEncoding { g_enc_end_calls++; }
@end

static GluonPtrRingEntry g_enc_ring_storage[4];
static GluonPtrRing g_enc_ring;
static GluonClassHookEntry g_enc_hook_storage[4];
static GluonClassHookTable g_enc_hook_table;
static id g_variant_pso = nil;

static IMP make_enc_set_pso_hook(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    return imp_implementationWithBlock(^(id self, id pso) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        uint64_t fmt = 0;
        if (gluon_ptr_ring_lookup(&g_enc_ring, (__bridge const void *)self, &fmt) &&
            gluon_overlay_select_pipeline_variant(80, (uint32_t)fmt, true) == GLUON_PIPELINE_SUBSTITUTE) {
            ((void (*)(id, SEL, id))orig)(self, sel, g_variant_pso);
            return;
        }
        ((void (*)(id, SEL, id))orig)(self, sel, pso);
    });
}

static IMP make_enc_end_hook(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    return imp_implementationWithBlock(^(id self) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        gluon_ptr_ring_consume(&g_enc_ring, (__bridge const void *)self, 0, 0, NULL);
        ((void (*)(id, SEL))orig)(self, sel);
    });
}

static void test_encoder_tracking_activation(void)
{
    gluon_ptr_ring_init(&g_enc_ring, g_enc_ring_storage, 4);
    gluon_class_hook_table_init(&g_enc_hook_table, g_enc_hook_storage, 4);
    _Atomic(int) state = GLUON_PIPELINE_TRACKING_INACTIVE;

    NSObject *orig_pso = [[NSObject alloc] init];
    g_variant_pso = [[NSObject alloc] init];
    g_enc_set_pso_calls = 0;
    g_enc_end_calls = 0;
    g_enc_last_pso = nil;

    /* Pre-activation encoder: INACTIVE -> not recorded, not hooked. */
    FakeEncoder *pre_enc = [[FakeEncoder alloc] init];
    GLUON_ASSERT(!gluon_pipeline_tracking_is_active(&state));
    GLUON_ASSERT(g_enc_ring.count == 0);
    GLUON_ASSERT(g_enc_hook_table.count == 0);

    /* Overlay PSO created -> ACTIVE (atomic transition). */
    GLUON_ASSERT(gluon_pipeline_tracking_activate(&state));
    GLUON_ASSERT(gluon_pipeline_tracking_is_active(&state));

    /* Post-activation encoder: recorded + hooked. */
    FakeEncoder *post_enc = [[FakeEncoder alloc] init];
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&g_enc_ring, (__bridge const void *)post_enc, 115, 0));
    bool ov = false;
    const GluonObjcClassHookSpec enc_specs[] = {
        {@selector(setRenderPipelineState:), make_enc_set_pso_hook, 0},
        {@selector(endEncoding), make_enc_end_hook, 1},
    };
    GLUON_ASSERT(gluon_objc_hook_class_slots_all(&g_enc_hook_table, [FakeEncoder class], enc_specs, 2, &ov));
    GLUON_ASSERT(!ov);

    /* Pre-activation encoder runs after class was hooked: ring misses, passes orig_pso through untouched. */
    [pre_enc setRenderPipelineState:orig_pso];
    GLUON_ASSERT(g_enc_set_pso_calls == 1 && g_enc_last_pso == orig_pso);
    [pre_enc endEncoding];
    GLUON_ASSERT(g_enc_end_calls == 1);

    /* Post-activation encoder: ring hits, substitutes variant, endEncoding consumes ring entry and calls orig. */
    [post_enc setRenderPipelineState:orig_pso];
    GLUON_ASSERT(g_enc_set_pso_calls == 2 && g_enc_last_pso == g_variant_pso);
    [post_enc endEncoding];
    GLUON_ASSERT(g_enc_end_calls == 2);
    GLUON_ASSERT(g_enc_ring.count == 0);
}

static void test_inherited_override_gap(void)
{
    GluonClassHookEntry table_storage[4];
    GluonClassHookTable table;
    gluon_class_hook_table_init(&table, table_storage, 4);
    gluon_ptr_ring_init(&g_enc_ring, g_enc_ring_storage, 4);
    g_enc_c_set_pso_calls = 0;
    g_enc_c_end_calls = 0;
    g_enc_last_pso = nil;
    g_variant_pso = [[NSObject alloc] init];
    NSObject *orig_pso = [[NSObject alloc] init];

    const GluonObjcClassHookSpec specs[] = {
        {@selector(setRenderPipelineState:), make_enc_set_pso_hook, 0},
        {@selector(endEncoding), make_enc_end_hook, 1},
    };
    bool overflow = false;
    GLUON_ASSERT(gluon_objc_hook_class_slots_all(&table, [FakeEncA class], specs, 2, &overflow));
    GLUON_ASSERT(!overflow);
    GLUON_ASSERT(gluon_objc_hook_class_slots_all(&table, [FakeEncB class], specs, 2, &overflow));
    GLUON_ASSERT(!overflow);

    FakeEncB *b = [[FakeEncB alloc] init];
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&g_enc_ring, (__bridge const void *)b, 115, 0));
    GLUON_ASSERT(g_enc_ring.count == 1);
    [b setRenderPipelineState:orig_pso];
    GLUON_ASSERT(g_enc_c_set_pso_calls == 1);
    [b endEncoding];
    GLUON_ASSERT(g_enc_c_end_calls == 1);
    GLUON_ASSERT(g_enc_ring.count == 0);
}

static void test_partial_failure_remembered(void)
{
    GluonClassHookEntry table_storage[4];
    GluonClassHookTable table;
    gluon_class_hook_table_init(&table, table_storage, 4);
    bool overflow = false;
    g_base_hook_calls = 0;
    const GluonObjcClassHookSpec bad_specs[] = {
        {@selector(methodA), make_hooked_method_a, 0},
        {@selector(methodB), make_null_hook, 1},
    };
    GLUON_ASSERT(!gluon_objc_hook_class_slots_all(&table, [FakeRollbackTarget class], bad_specs, 2, &overflow));
    GluonClassHookEntry *failed_entry = gluon_class_hook_find_exact(
        &table, (__bridge const void *)[FakeRollbackTarget class]);
    GLUON_ASSERT(failed_entry != NULL && failed_entry->outcome == GLUON_CLASS_HOOK_FAILED);
    GLUON_ASSERT(!gluon_objc_hook_class_slots_all(&table, [FakeRollbackTarget class], bad_specs, 2, &overflow));
    FakeRollbackTarget *rt = [[FakeRollbackTarget alloc] init];
    GLUON_ASSERT([rt methodA] == 55);
    GLUON_ASSERT(g_base_hook_calls == 0);
}

static size_t count_substr(const char *haystack, const char *needle)
{
    size_t count = 0;
    size_t nlen = strlen(needle);
    const char *p = haystack;
    while ((p = strstr(p, needle)) != NULL) {
        count++;
        p += nlen;
    }
    return count;
}

static void test_prepare_before_touch_remembered(void)
{
    GluonClassHookEntry storage[4];
    GluonClassHookTable table;
    gluon_class_hook_table_init(&table, storage, 4);

    Method m_a = class_getInstanceMethod([FakePrepareTarget class], @selector(methodA));
    g_prepare_orig_a = method_getImplementation(m_a);
    g_prepare_make_a_calls = 0;
    g_prepare_make_b_calls = 0;
    g_other_swizzler_calls = 0;

    const GluonObjcClassHookSpec prep_specs[] = {
        {@selector(methodA), make_prepare_hook_a, 0},
        {@selector(methodB), make_prepare_fail_b, 1},
    };

    fflush(stderr);
    int saved_stderr = dup(STDERR_FILENO);
    FILE *tmp = tmpfile();
    GLUON_ASSERT(saved_stderr >= 0 && tmp != NULL);
    dup2(fileno(tmp), STDERR_FILENO);

    bool overflow = false;
    GLUON_ASSERT(!gluon_objc_hook_class_slots_all(&table, [FakePrepareTarget class], prep_specs, 2, &overflow));
    GLUON_ASSERT(!gluon_objc_hook_class_slots_all(&table, [FakePrepareTarget class], prep_specs, 2, &overflow));
    GLUON_ASSERT(!gluon_objc_hook_class_slots_all(&table, [FakePrepareTarget class], prep_specs, 2, &overflow));

    fflush(stderr);
    dup2(saved_stderr, STDERR_FILENO);
    close(saved_stderr);

    char log_buf[1024];
    rewind(tmp);
    size_t nread = fread(log_buf, 1, sizeof(log_buf) - 1, tmp);
    log_buf[nread] = '\0';
    fclose(tmp);

    GLUON_ASSERT(count_substr(log_buf, "objc_hook: cannot hook FakePrepareTarget") == 1);
    GLUON_ASSERT(g_prepare_make_a_calls == 1 && g_prepare_make_b_calls == 1);
    GLUON_ASSERT(method_getImplementation(m_a) == (IMP)other_swizzler_method_a);
    FakePrepareTarget *pt = [[FakePrepareTarget alloc] init];
    GLUON_ASSERT([pt methodA] == 1066 && g_other_swizzler_calls == 1);
}

static void test_metal4_incomplete_vs_complete_drawable(void)
{
    FakeIncompleteDrawable *inc = [[FakeIncompleteDrawable alloc] init];
    GLUON_ASSERT(!gluon_metal4_ensure_drawable_hooked(inc));
    GLUON_ASSERT(!gluon_metal4_ensure_drawable_hooked(inc));

    FakeCompleteDrawable *comp = [[FakeCompleteDrawable alloc] init];
    GLUON_ASSERT(gluon_metal4_ensure_drawable_hooked(comp));
    GLUON_ASSERT(gluon_metal4_ensure_drawable_hooked(comp));
}

@interface FakeConcurrentCommitTarget : NSObject
- (int)methodA;
- (int)methodB;
@end
@implementation FakeConcurrentCommitTarget
- (int)methodA { return 11; }
- (int)methodB { return 22; }
@end

static IMP g_concurrent_orig_a = NULL;
static int g_concurrent_other_calls = 0;
static int concurrent_other_a(id self, SEL _cmd)
{
    g_concurrent_other_calls++;
    return ((int (*)(id, SEL))g_concurrent_orig_a)(self, _cmd) + 500;
}

static IMP make_concurrent_commit_hook_b(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    /* Another swizzler modifies methodA after prepare_slots_readonly, before commit. */
    Method m = class_getInstanceMethod([FakeConcurrentCommitTarget class], @selector(methodA));
    method_setImplementation(m, (IMP)concurrent_other_a);
    return make_hooked_method_b(sel, orig_slot);
}

@interface FakePartialBase : NSObject
- (int)methodA;
- (int)methodB;
@end
@implementation FakePartialBase
- (int)methodA { return 30; }
- (int)methodB { return 40; }
@end

@interface FakePartialSub : FakePartialBase
@end
@implementation FakePartialSub
@end

static int g_partial_other_b_calls = 0;
static int partial_other_b(id self, SEL _cmd)
{
    (void)self;
    (void)_cmd;
    g_partial_other_b_calls++;
    return 999;
}

static IMP make_partial_race_hook_b(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    /* Simulate another swizzler adding methodB directly onto FakePartialSub before commit. */
    Method m = class_getInstanceMethod([FakePartialSub class], @selector(methodB));
    class_addMethod([FakePartialSub class], @selector(methodB), (IMP)partial_other_b, method_getTypeEncoding(m));
    return make_hooked_method_b(sel, orig_slot);
}

static void test_commit_race_chaining(void)
{
    GluonClassHookEntry storage[4];
    GluonClassHookTable table;
    gluon_class_hook_table_init(&table, storage, 4);

    Method m_a = class_getInstanceMethod([FakeConcurrentCommitTarget class], @selector(methodA));
    g_concurrent_orig_a = method_getImplementation(m_a);
    g_concurrent_other_calls = 0;
    const GluonObjcClassHookSpec conc_specs[] = {
        {@selector(methodA), make_hooked_method_a, 0},
        {@selector(methodB), make_concurrent_commit_hook_b, 1},
    };
    bool overflow = false;
    GLUON_ASSERT(gluon_objc_hook_class_slots_all(&table, [FakeConcurrentCommitTarget class], conc_specs, 2, &overflow));
    GluonClassHookEntry *ce = gluon_class_hook_find_exact(
        &table, (__bridge const void *)[FakeConcurrentCommitTarget class]);
    GLUON_ASSERT(ce != NULL && ce->outcome == GLUON_CLASS_HOOK_OK && ce->installed_mask == 3U);
    FakeConcurrentCommitTarget *ct = [[FakeConcurrentCommitTarget alloc] init];
    GLUON_ASSERT([ct methodA] == 611 && g_concurrent_other_calls == 1);
    GLUON_ASSERT([ct methodB] == 222);
}

static void test_partial_subclass_race_chaining(void)
{
    GluonClassHookEntry storage[4];
    GluonClassHookTable table;
    gluon_class_hook_table_init(&table, storage, 4);
    bool overflow = false;
    g_base_hook_calls = 0;
    g_partial_other_b_calls = 0;
    const GluonObjcClassHookSpec part_specs[] = {
        {@selector(methodA), make_hooked_method_a, 0},
        {@selector(methodB), make_partial_race_hook_b, 1},
    };
    GLUON_ASSERT(gluon_objc_hook_class_slots_all(&table, [FakePartialSub class], part_specs, 2, &overflow));
    GluonClassHookEntry *pe = gluon_class_hook_find_exact(&table, (__bridge const void *)[FakePartialSub class]);
    GLUON_ASSERT(pe != NULL && pe->outcome == GLUON_CLASS_HOOK_OK && pe->installed_mask == 3U);
    GLUON_ASSERT(atomic_load_explicit(&pe->orig_imps[0], memory_order_acquire) != 0);
    GLUON_ASSERT(atomic_load_explicit(&pe->orig_imps[1], memory_order_acquire) != 0);
    FakePartialSub *ps = [[FakePartialSub alloc] init];
    GLUON_ASSERT([ps methodA] == 130 && g_base_hook_calls == 1);
    GLUON_ASSERT([ps methodB] == 1199 && g_partial_other_b_calls == 1);
}

static void test_published_lookup_and_registry_helper(void)
{
    GluonClassHookEntry storage[4];
    GluonClassHookTable table;
    gluon_class_hook_table_init(&table, storage, 4);
    bool overflow = false;
    const GluonObjcClassHookSpec specs[] = {{@selector(methodA), make_hooked_method_a, 0}};
    GLUON_ASSERT(gluon_objc_hook_class_slots_all(&table, [FakePartialSub class], specs, 1, &overflow));

    GluonClassHookOutcome out = GLUON_CLASS_HOOK_UNDECIDED;
    GLUON_ASSERT(gluon_class_hook_lookup_published(storage, table.count,
                                                   (__bridge const void *)[FakePartialSub class], &out));
    GLUON_ASSERT(out == GLUON_CLASS_HOOK_OK);
    GLUON_ASSERT(!gluon_class_hook_lookup_published(storage, table.count,
                                                    (__bridge const void *)[FakeOverflowB class], &out));

    static GluonClassHookEntry reg_storage[1];
    static GluonClassHookRegistry reg = {
        .storage = reg_storage,
        .capacity = 1,
        .lock = OS_UNFAIR_LOCK_INIT,
        .label = "test: registry",
    };
    const GluonObjcClassHookSpec reg_specs[] = {{@selector(methodA), make_hooked_method_a, 0}};
    GLUON_ASSERT(gluon_objc_ensure_class_hooked(&reg, [FakeOverflowA class], reg_specs, 1));
    GLUON_ASSERT(gluon_objc_ensure_class_hooked(&reg, [FakeOverflowA class], reg_specs, 1));
    GLUON_ASSERT(!gluon_objc_ensure_class_hooked(&reg, [FakeOverflowB class], reg_specs, 1));
}

/* --- Item 5: Metal 3 exchange vs replace-and-chain --- */

static int g_replaced_present_calls = 0;
static int g_replaced_orig_calls = 0;
static IMP g_replaced_prev_imp = NULL;
static IMP g_test_hook_orig_imp = NULL;
static IMP g_test_steam_imp = NULL;
static GluonMetal3HookMode g_test_mode = GLUON_METAL3_HOOK_NONE;
static bool g_test_triggered = false;
static Class g_test_cb_cls = Nil;
static IMP g_test_init_imp = NULL;
static SEL g_test_hook_sel = NULL;

@interface FakeCmdBufExchange : NSObject
- (void)presentDrawable:(id)drawable;
@end
@implementation FakeCmdBufExchange
- (void)presentDrawable:(id)drawable
{
    (void)drawable;
    g_orig_present_calls++;
}
@end

static void fake_steamoverlay_exchange_imp(id self, SEL _cmd, id drawable)
{
    (void)_cmd;
    g_overlay_present_calls++;
    SEL orig_sel = sel_registerName("steamoverlay_presentDrawable:");
    IMP orig_imp = method_getImplementation(class_getInstanceMethod(object_getClass(self), orig_sel));
    if (orig_imp != NULL) {
        ((void (*)(id, SEL, id))orig_imp)(self, orig_sel, drawable);
    }
}

@interface FakeSteamAppExchange : NSObject
- (instancetype)init;
- (instancetype)steammetalhook_init;
@end
@implementation FakeSteamAppExchange
- (instancetype)init { return [super init]; }
- (instancetype)steammetalhook_init
{
    SEL present_sel = @selector(presentDrawable:);
    SEL overlay_sel = sel_registerName("steamoverlay_presentDrawable:");
    Method m1 = class_getInstanceMethod([FakeCmdBufExchange class], present_sel);
    class_addMethod([FakeCmdBufExchange class], overlay_sel, (IMP)fake_steamoverlay_exchange_imp,
                    method_getTypeEncoding(m1));
    Method m2 = class_getInstanceMethod([FakeCmdBufExchange class], overlay_sel);
    method_exchangeImplementations(m1, m2);
    return self;
}
@end

@interface FakeCmdBufReplace : NSObject
- (void)presentDrawable:(id)drawable;
@end
@implementation FakeCmdBufReplace
- (void)presentDrawable:(id)drawable
{
    (void)drawable;
    g_replaced_orig_calls++;
}
@end

static void fake_steamoverlay_replace_imp(id self, SEL _cmd, id drawable)
{
    g_replaced_present_calls++;
    GLUON_ASSERT(g_replaced_prev_imp != NULL);
    ((void (*)(id, SEL, id))g_replaced_prev_imp)(self, _cmd, drawable);
}

@interface FakeSteamAppReplace : NSObject
- (instancetype)init;
- (instancetype)steammetalhook_init;
@end
@implementation FakeSteamAppReplace
- (instancetype)init { return [super init]; }
- (instancetype)steammetalhook_init
{
    SEL present_sel = @selector(presentDrawable:);
    Method m1 = class_getInstanceMethod([FakeCmdBufReplace class], present_sel);
    g_replaced_prev_imp = method_setImplementation(m1, (IMP)fake_steamoverlay_replace_imp);
    return self;
}
@end

static void test_pre_present_hook(id self, SEL _cmd, id drawable)
{
    bool just_triggered = false;
    if (!g_test_triggered) {
        g_test_triggered = true;
        just_triggered = true;
        GLUON_ASSERT(gluon_metal3_run_trigger(g_test_cb_cls, g_test_init_imp, g_test_hook_sel,
                                        (IMP)test_pre_present_hook, &g_test_steam_imp, &g_test_mode));
    }
    if (g_test_steam_imp != NULL &&
        gluon_metal3_resolve_dispatch(g_test_mode, just_triggered, _cmd == @selector(presentDrawable:)) ==
            GLUON_METAL3_CALL_EXCHANGED) {
        ((void (*)(id, SEL, id))g_test_steam_imp)(self, _cmd, drawable);
        return;
    }
    ((void (*)(id, SEL, id))g_test_hook_orig_imp)(self, _cmd, drawable);
}

static void test_metal3_exchange_mode(void)
{
    g_orig_present_calls = 0;
    g_overlay_present_calls = 0;
    g_test_triggered = false;
    g_test_steam_imp = NULL;
    g_test_mode = GLUON_METAL3_HOOK_NONE;
    g_test_cb_cls = [FakeCmdBufExchange class];
    g_test_hook_sel = sel_registerName("steammetalhook_init");

    Method m_init_ex = class_getInstanceMethod([FakeSteamAppExchange class], @selector(init));
    Method m_hook_ex = class_getInstanceMethod([FakeSteamAppExchange class], g_test_hook_sel);
    method_exchangeImplementations(m_init_ex, m_hook_ex);
    g_test_init_imp = method_getImplementation(class_getInstanceMethod([FakeSteamAppExchange class], @selector(init)));

    Method m_pres_ex = class_getInstanceMethod(g_test_cb_cls, @selector(presentDrawable:));
    g_test_hook_orig_imp = method_setImplementation(m_pres_ex, (IMP)test_pre_present_hook);

    FakeCmdBufExchange *cb_ex = [[FakeCmdBufExchange alloc] init];
    [cb_ex presentDrawable:nil];
    GLUON_ASSERT(g_test_mode == GLUON_METAL3_HOOK_EXCHANGED);
    GLUON_ASSERT(g_overlay_present_calls == 1 && g_orig_present_calls == 1);
    [cb_ex presentDrawable:nil];
    GLUON_ASSERT(g_overlay_present_calls == 2 && g_orig_present_calls == 2);
}

static void test_metal3_replace_mode(void)
{
    g_replaced_present_calls = 0;
    g_replaced_orig_calls = 0;
    g_replaced_prev_imp = NULL;
    g_test_triggered = false;
    g_test_steam_imp = NULL;
    g_test_mode = GLUON_METAL3_HOOK_NONE;
    g_test_cb_cls = [FakeCmdBufReplace class];
    g_test_hook_sel = sel_registerName("steammetalhook_init");

    Method m_init_rp = class_getInstanceMethod([FakeSteamAppReplace class], @selector(init));
    Method m_hook_rp = class_getInstanceMethod([FakeSteamAppReplace class], g_test_hook_sel);
    method_exchangeImplementations(m_init_rp, m_hook_rp);
    g_test_init_imp = method_getImplementation(class_getInstanceMethod([FakeSteamAppReplace class], @selector(init)));

    Method m_pres_rp = class_getInstanceMethod(g_test_cb_cls, @selector(presentDrawable:));
    g_test_hook_orig_imp = method_setImplementation(m_pres_rp, (IMP)test_pre_present_hook);

    FakeCmdBufReplace *cb_rp = [[FakeCmdBufReplace alloc] init];
    [cb_rp presentDrawable:nil];
    GLUON_ASSERT(g_test_mode == GLUON_METAL3_HOOK_REPLACED);
    GLUON_ASSERT(g_replaced_present_calls == 1 && g_replaced_orig_calls == 1);
    [cb_rp presentDrawable:nil];
    GLUON_ASSERT(g_replaced_present_calls == 2 && g_replaced_orig_calls == 2);
}

int main(void)
{
    @autoreleasepool {
        GLUON_RUN_TEST(test_objc_hook_hierarchy_top_down);
        GLUON_RUN_TEST(test_objc_hook_hierarchy_bottom_up);
        GLUON_RUN_TEST(test_objc_hook_table_overflow);
        GLUON_RUN_TEST(test_encoder_tracking_activation);
        GLUON_RUN_TEST(test_inherited_override_gap);
        GLUON_RUN_TEST(test_partial_failure_remembered);
        GLUON_RUN_TEST(test_prepare_before_touch_remembered);
        GLUON_RUN_TEST(test_metal4_incomplete_vs_complete_drawable);
        GLUON_RUN_TEST(test_commit_race_chaining);
        GLUON_RUN_TEST(test_partial_subclass_race_chaining);
        GLUON_RUN_TEST(test_published_lookup_and_registry_helper);
        GLUON_RUN_TEST(test_metal3_exchange_mode);
        GLUON_RUN_TEST(test_metal3_replace_mode);
        printf("overlay_objc_test: %d passed\n", g_gluon_tests_run);
    }
    return 0;
}
