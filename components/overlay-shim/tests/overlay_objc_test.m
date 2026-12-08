#import "../metal3_trigger.h"
#import "../metal4_bridge.h"
#import "../objc_hook.h"
#import "../overlay_limits.h"
#import "../overlay_policy.h"
#import "../ptr_ring.h"
#import "gluon_test.h"

#import <Foundation/Foundation.h>
#import <Metal/MTLPixelFormat.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdio.h>
#import <string.h>
#import <unistd.h>

static int g_orig_present_calls = 0;
static int g_overlay_present_calls = 0;

/* --- Per-class hooks (objc_hook) --- */

@interface FakeBase : NSObject
- (int)methodA;
- (int)methodB;
@end
@implementation FakeBase
- (int)methodA {
    return 10;
}
- (int)methodB {
    return 20;
}
@end

/* Overrides methodA (calling super) and inherits methodB. */
@interface FakeSub : FakeBase
@end
@implementation FakeSub
- (int)methodA {
    return [super methodA] + 1;
}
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
- (int)methodA {
    return 10;
}
- (int)methodB {
    return 20;
}
@end

@interface FakeSubRev : FakeBaseRev
@end
@implementation FakeSubRev
- (int)methodA {
    return [super methodA] + 1;
}
@end

@interface FakeMissingB : NSObject
- (int)methodA;
@end
@implementation FakeMissingB
- (int)methodA {
    return 55;
}
@end

@interface FakeSwizzled : NSObject
- (int)methodA;
- (int)methodB;
@end
@implementation FakeSwizzled
- (int)methodA {
    return 11;
}
- (int)methodB {
    return 22;
}
@end

@interface FakeRaceBase : NSObject
- (int)methodA;
- (int)methodB;
@end
@implementation FakeRaceBase
- (int)methodA {
    return 30;
}
- (int)methodB {
    return 40;
}
@end

@interface FakeRaceSub : FakeRaceBase
@end
@implementation FakeRaceSub
@end

@interface FakeIncompleteDrawable : NSObject
- (void)present;
- (void)presentAtTime:(CFTimeInterval)time;
@end
@implementation FakeIncompleteDrawable
- (void)present {
}
- (void)presentAtTime:(CFTimeInterval)time {
    (void)time;
}
@end

@interface FakeCompleteDrawable : NSObject
- (void)present;
- (void)presentAtTime:(CFTimeInterval)time;
- (void)presentAfterMinimumDuration:(CFTimeInterval)duration;
@end
@implementation FakeCompleteDrawable
- (void)present {
}
- (void)presentAtTime:(CFTimeInterval)time {
    (void)time;
}
- (void)presentAfterMinimumDuration:(CFTimeInterval)duration {
    (void)duration;
}
@end

static int g_hook_calls = 0;

static IMP make_hook_a(SEL sel, const _Atomic(uintptr_t) *orig_slot) {
    return imp_implementationWithBlock(^int(id self) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        g_hook_calls++;
        return ((int (*)(id, SEL))orig)(self, sel) + 100;
    });
}

static IMP make_hook_b(SEL sel, const _Atomic(uintptr_t) *orig_slot) {
    return imp_implementationWithBlock(^int(id self) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        g_hook_calls++;
        return ((int (*)(id, SEL))orig)(self, sel) + 200;
    });
}

static bool hook_ab(GluonClassHookRegistry *reg, Class cls) {
    const GluonObjcClassHookSpec specs[] = {
        {@selector(methodA), make_hook_a},
        {@selector(methodB), make_hook_b},
    };
    return gluon_objc_hook_class(reg, cls, specs, 2);
}

static void test_objc_hook_hierarchy_top_down(void) {
    GluonClassHookRegistry reg = GLUON_CLASS_HOOK_REGISTRY_INIT("test");
    g_hook_calls = 0;
    GLUON_ASSERT(hook_ab(&reg, [FakeBase class]));
    GLUON_ASSERT(hook_ab(&reg, [FakeSub class]));
    GLUON_ASSERT(hook_ab(&reg, [FakeGrandSub class]));

    FakeBase *base = [[FakeBase alloc] init];
    FakeSub *sub = [[FakeSub alloc] init];
    FakeGrandSub *grand = [[FakeGrandSub alloc] init];
    GLUON_ASSERT([base methodA] == 110);
    GLUON_ASSERT([base methodB] == 220);
    /* Sub.methodA -> its hook (+100) -> Sub's own (+1) -> [super methodA] -> Base's hook (+100) -> 10. */
    GLUON_ASSERT([sub methodA] == 211);
    /* methodB is inherited from the hooked Base, so it runs Base's hook once, not a second one of its own. */
    GLUON_ASSERT([sub methodB] == 220);
    GLUON_ASSERT([grand methodA] == 211);
    GLUON_ASSERT([grand methodB] == 220);
    GLUON_ASSERT(g_hook_calls == 8);
}

static void test_objc_hook_hierarchy_bottom_up(void) {
    GluonClassHookRegistry reg = GLUON_CLASS_HOOK_REGISTRY_INIT("test");
    g_hook_calls = 0;
    GLUON_ASSERT(hook_ab(&reg, [FakeSubRev class]));
    GLUON_ASSERT(hook_ab(&reg, [FakeBaseRev class]));

    FakeBaseRev *base = [[FakeBaseRev alloc] init];
    FakeSubRev *sub = [[FakeSubRev alloc] init];
    GLUON_ASSERT([base methodA] == 110);
    GLUON_ASSERT([base methodB] == 220);
    GLUON_ASSERT([sub methodA] == 211);
    /* The subclass got its own methodB hook before Base was hooked; it calls Base's original, not Base's hook. */
    GLUON_ASSERT([sub methodB] == 220);
    GLUON_ASSERT(g_hook_calls == 5);
}

static void test_objc_hook_registry_full(void) {
    GluonClassHookRegistry reg = GLUON_CLASS_HOOK_REGISTRY_INIT("test");
    const GluonObjcClassHookSpec specs[] = {{@selector(methodA), make_hook_a}};
    Class last = Nil;
    for (int i = 0; i <= GLUON_MAX_HOOKED_CLASSES; i++) {
        char name[32];
        snprintf(name, sizeof(name), "FakeFullSub%d", i);
        last = objc_allocateClassPair([FakeMissingB class], name, 0);
        class_addMethod(last, @selector(methodA), imp_implementationWithBlock(^int(id self) {
                            (void)self;
                            return 7;
                        }),
                        "i@:");
        objc_registerClassPair(last);
        GLUON_ASSERT(gluon_objc_hook_class(&reg, last, specs, 1) == (i < GLUON_MAX_HOOKED_CLASSES));
    }
    /* The class past the limit is left untouched. */
    GLUON_ASSERT(((int (*)(id, SEL))objc_msgSend)([[last alloc] init], @selector(methodA)) == 7);
}

static void test_objc_hook_missing_selector_touches_nothing(void) {
    GluonClassHookRegistry reg = GLUON_CLASS_HOOK_REGISTRY_INIT("test");
    g_hook_calls = 0;
    IMP before = method_getImplementation(class_getInstanceMethod([FakeMissingB class], @selector(methodA)));

    fflush(stderr);
    int saved_stderr = dup(STDERR_FILENO);
    FILE *tmp = tmpfile();
    GLUON_ASSERT(saved_stderr >= 0 && tmp != NULL);
    dup2(fileno(tmp), STDERR_FILENO);
    GLUON_ASSERT(!hook_ab(&reg, [FakeMissingB class]));
    GLUON_ASSERT(!hook_ab(&reg, [FakeMissingB class]));
    fflush(stderr);
    dup2(saved_stderr, STDERR_FILENO);
    close(saved_stderr);

    char log_buf[1024];
    rewind(tmp);
    size_t nread = fread(log_buf, 1, sizeof(log_buf) - 1, tmp);
    log_buf[nread] = '\0';
    fclose(tmp);

    const char *first = strstr(log_buf, "objc_hook: cannot hook FakeMissingB (missing methodB)");
    GLUON_ASSERT(first != NULL && strstr(first + 1, "objc_hook: cannot hook") == NULL);
    GLUON_ASSERT(method_getImplementation(class_getInstanceMethod([FakeMissingB class], @selector(methodA))) == before);
    GLUON_ASSERT([[[FakeMissingB alloc] init] methodA] == 55 && g_hook_calls == 0);
}

static IMP g_swizzled_orig_a = NULL;
static int swizzler_a(id self, SEL _cmd) {
    return ((int (*)(id, SEL))g_swizzled_orig_a)(self, _cmd) + 500;
}

static IMP make_hook_b_after_swizzling_a(SEL sel, const _Atomic(uintptr_t) *orig_slot) {
    /* Another library swizzles methodA after it was resolved and before it is replaced. */
    Method m = class_getInstanceMethod([FakeSwizzled class], @selector(methodA));
    g_swizzled_orig_a = method_setImplementation(m, (IMP)swizzler_a);
    return make_hook_b(sel, orig_slot);
}

static void test_objc_hook_calls_the_imp_it_replaced(void) {
    GluonClassHookRegistry reg = GLUON_CLASS_HOOK_REGISTRY_INIT("test");
    /* methodB's hook is built first, so methodA's hook replaces the other library's IMP and must call it. */
    const GluonObjcClassHookSpec specs[] = {
        {@selector(methodB), make_hook_b_after_swizzling_a},
        {@selector(methodA), make_hook_a},
    };
    GLUON_ASSERT(gluon_objc_hook_class(&reg, [FakeSwizzled class], specs, 2));
    FakeSwizzled *obj = [[FakeSwizzled alloc] init];
    GLUON_ASSERT([obj methodA] == 611);
    GLUON_ASSERT([obj methodB] == 222);
}

static int race_other_b(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    return 999;
}

static IMP make_hook_a_while_b_is_added(SEL sel, const _Atomic(uintptr_t) *orig_slot) {
    /* Another library adds methodB to the subclass while the hooks are being installed. */
    class_addMethod([FakeRaceSub class], @selector(methodB), (IMP)race_other_b, "i@:");
    return make_hook_a(sel, orig_slot);
}

static void test_objc_hook_hooks_a_method_added_meanwhile(void) {
    GluonClassHookRegistry reg = GLUON_CLASS_HOOK_REGISTRY_INIT("test");
    g_hook_calls = 0;
    const GluonObjcClassHookSpec specs[] = {
        {@selector(methodA), make_hook_a_while_b_is_added},
        {@selector(methodB), make_hook_b},
    };
    GLUON_ASSERT(gluon_objc_hook_class(&reg, [FakeRaceSub class], specs, 2));
    /* methodB was inherited when resolved but defined by FakeRaceSub when installed: its hook wraps the new one. */
    FakeRaceSub *obj = [[FakeRaceSub alloc] init];
    GLUON_ASSERT([obj methodA] == 130);
    GLUON_ASSERT([obj methodB] == 1199 && g_hook_calls == 2);
}

static void test_metal4_hooks_only_complete_drawables(void) {
    FakeIncompleteDrawable *inc = [[FakeIncompleteDrawable alloc] init];
    GLUON_ASSERT(!gluon_metal4_ensure_drawable_hooked(inc));
    GLUON_ASSERT(!gluon_metal4_ensure_drawable_hooked(inc));

    FakeCompleteDrawable *comp = [[FakeCompleteDrawable alloc] init];
    GLUON_ASSERT(gluon_metal4_ensure_drawable_hooked(comp));
    GLUON_ASSERT(gluon_metal4_ensure_drawable_hooked(comp));
}

/* --- Encoder tracking: hooks substitute the variant pipeline only for tracked encoders --- */

static int g_enc_set_pso_calls = 0;
static int g_enc_end_calls = 0;
static id g_enc_last_pso = nil;

@interface FakeEncoder : NSObject
- (void)setRenderPipelineState:(id)pso;
- (void)endEncoding;
@end
@implementation FakeEncoder
- (void)setRenderPipelineState:(id)pso {
    g_enc_set_pso_calls++;
    g_enc_last_pso = pso;
}
- (void)endEncoding {
    g_enc_end_calls++;
}
@end

/* FakeEncA (hooked) <- FakeEncC (overrides both, not hooked) <- FakeEncB */
static int g_enc_c_set_pso_calls = 0;
static int g_enc_c_end_calls = 0;

@interface FakeEncA : NSObject
- (void)setRenderPipelineState:(id)pso;
- (void)endEncoding;
@end
@implementation FakeEncA
- (void)setRenderPipelineState:(id)pso {
    (void)pso;
}
- (void)endEncoding {
}
@end

@interface FakeEncC : FakeEncA
@end
@implementation FakeEncC
- (void)setRenderPipelineState:(id)pso {
    g_enc_c_set_pso_calls++;
    [super setRenderPipelineState:pso];
}
- (void)endEncoding {
    g_enc_c_end_calls++;
    [super endEncoding];
}
@end

@interface FakeEncB : FakeEncC
@end
@implementation FakeEncB
@end

static GluonPtrRingEntry g_enc_ring_storage[4];
static GluonPtrRing g_enc_ring;
static id g_variant_pso = nil;

static IMP make_enc_set_pso_hook(SEL sel, const _Atomic(uintptr_t) *orig_slot) {
    return imp_implementationWithBlock(^(id self, id pso) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        uint64_t fmt = 0;
        if (gluon_ptr_ring_lookup(&g_enc_ring, (__bridge const void *)self, &fmt) &&
            gluon_overlay_select_pipeline_variant(MTLPixelFormatBGRA8Unorm, (MTLPixelFormat)fmt) ==
                GLUON_PIPELINE_SUBSTITUTE) {
            ((void (*)(id, SEL, id))orig)(self, sel, g_variant_pso);
            return;
        }
        ((void (*)(id, SEL, id))orig)(self, sel, pso);
    });
}

static IMP make_enc_end_hook(SEL sel, const _Atomic(uintptr_t) *orig_slot) {
    return imp_implementationWithBlock(^(id self) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        gluon_ptr_ring_consume(&g_enc_ring, (__bridge const void *)self, 0, 0, NULL);
        ((void (*)(id, SEL))orig)(self, sel);
    });
}

static bool hook_encoder(GluonClassHookRegistry *reg, Class cls) {
    const GluonObjcClassHookSpec specs[] = {
        {@selector(setRenderPipelineState:), make_enc_set_pso_hook},
        {@selector(endEncoding), make_enc_end_hook},
    };
    return gluon_objc_hook_class(reg, cls, specs, 2);
}

static void test_encoder_hooks_substitute_for_tracked_encoders(void) {
    GluonClassHookRegistry reg = GLUON_CLASS_HOOK_REGISTRY_INIT("test");
    gluon_ptr_ring_init(&g_enc_ring, g_enc_ring_storage, 4);

    NSObject *orig_pso = [[NSObject alloc] init];
    g_variant_pso = [[NSObject alloc] init];
    g_enc_set_pso_calls = 0;
    g_enc_end_calls = 0;
    g_enc_last_pso = nil;

    FakeEncoder *pre_enc = [[FakeEncoder alloc] init];
    FakeEncoder *post_enc = [[FakeEncoder alloc] init];
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&g_enc_ring, (__bridge const void *)post_enc, MTLPixelFormatRGBA16Float, 0));
    GLUON_ASSERT(hook_encoder(&reg, [FakeEncoder class]));

    /* An untracked encoder of the hooked class passes its pipeline through untouched. */
    [pre_enc setRenderPipelineState:orig_pso];
    GLUON_ASSERT(g_enc_set_pso_calls == 1 && g_enc_last_pso == orig_pso);
    [pre_enc endEncoding];
    GLUON_ASSERT(g_enc_end_calls == 1);

    /* A tracked encoder gets the variant, and endEncoding forgets it. */
    [post_enc setRenderPipelineState:orig_pso];
    GLUON_ASSERT(g_enc_set_pso_calls == 2 && g_enc_last_pso == g_variant_pso);
    [post_enc endEncoding];
    GLUON_ASSERT(g_enc_end_calls == 2);
    GLUON_ASSERT(g_enc_ring.count == 0);
}

static void test_encoder_hook_below_unhooked_override(void) {
    GluonClassHookRegistry reg = GLUON_CLASS_HOOK_REGISTRY_INIT("test");
    gluon_ptr_ring_init(&g_enc_ring, g_enc_ring_storage, 4);
    g_enc_c_set_pso_calls = 0;
    g_enc_c_end_calls = 0;
    g_variant_pso = [[NSObject alloc] init];
    NSObject *orig_pso = [[NSObject alloc] init];

    GLUON_ASSERT(hook_encoder(&reg, [FakeEncA class]));
    /* FakeEncB inherits FakeEncC's overrides, which FakeEncA's hooks do not cover: B needs hooks of its own. */
    GLUON_ASSERT(hook_encoder(&reg, [FakeEncB class]));

    FakeEncB *b = [[FakeEncB alloc] init];
    GLUON_ASSERT(!gluon_ptr_ring_upsert(&g_enc_ring, (__bridge const void *)b, MTLPixelFormatRGBA16Float, 0));
    [b setRenderPipelineState:orig_pso];
    GLUON_ASSERT(g_enc_c_set_pso_calls == 1);
    [b endEncoding];
    GLUON_ASSERT(g_enc_c_end_calls == 1);
    GLUON_ASSERT(g_enc_ring.count == 0);
}

/* --- Metal 3: starting the overlay's hooks late --- */

static void test_metal3_skip_reasons(void) {
    GLUON_ASSERT(gluon_metal3_skip_reason(true, false, false, true) == NULL);
    GLUON_ASSERT(strcmp(gluon_metal3_skip_reason(false, false, false, true), "no Metal command buffer class") == 0);
    GLUON_ASSERT(strstr(gluon_metal3_skip_reason(true, true, false, true), "already installed") != NULL);
    GLUON_ASSERT(strstr(gluon_metal3_skip_reason(true, false, true, true), "OpenGL") != NULL);
    GLUON_ASSERT(strstr(gluon_metal3_skip_reason(true, false, false, false), "installer") != NULL);
}

@interface FakeCommandBuffer : NSObject
- (void)presentDrawable:(id)drawable;
@end
@implementation FakeCommandBuffer
- (void)presentDrawable:(id)drawable {
    (void)drawable;
    g_orig_present_calls++;
}
@end

/* Steam's hook in the swapping style: steamoverlay_presentDrawable: holds what presentDrawable: was. */
static void fake_steam_present(id self, SEL _cmd, id drawable) {
    (void)_cmd;
    g_overlay_present_calls++;
    ((void (*)(id, SEL, id))objc_msgSend)(self, sel_registerName("steamoverlay_presentDrawable:"), drawable);
}

/* Stands in for NSApplication after the overlay swapped its installer with init. */
@interface FakeSteamApp : NSObject
- (instancetype)steammetalhook_init;
@end
@implementation FakeSteamApp
/* Its own init, as NSApplication has, so that swapping it leaves NSObject's alone. */
- (instancetype)init {
    return [super init];
}
- (instancetype)steammetalhook_init {
    SEL overlay_sel = sel_registerName("steamoverlay_presentDrawable:");
    Method present = class_getInstanceMethod([FakeCommandBuffer class], @selector(presentDrawable:));
    class_addMethod([FakeCommandBuffer class], overlay_sel, (IMP)fake_steam_present, method_getTypeEncoding(present));
    method_exchangeImplementations(present, class_getInstanceMethod([FakeCommandBuffer class], overlay_sel));
    /* Like the real installer, end with the swapped-out init; on the trigger's dummy this returns the dummy. */
    return [self steammetalhook_init];
}
@end

/* The trigger starts once per process, so this is the one test of the production path. Steam's other style (replace
 * presentDrawable: and call the IMP it replaced) nests the same way and goes through the same code. */
static void test_metal3_trigger_starts_steam_hooks_on_the_first_present(void) {
    Method init = class_getInstanceMethod([FakeSteamApp class], @selector(init));
    Method installer = class_getInstanceMethod([FakeSteamApp class], sel_registerName("steammetalhook_init"));
    method_exchangeImplementations(init, installer);
    g_orig_present_calls = 0;
    g_overlay_present_calls = 0;
    gluon_metal3_install_trigger([FakeCommandBuffer class], [FakeSteamApp class]);

    FakeCommandBuffer *cb = [[FakeCommandBuffer alloc] init];
    [cb presentDrawable:nil];
    GLUON_ASSERT(g_overlay_present_calls == 1 && g_orig_present_calls == 1);
    [cb presentDrawable:nil];
    GLUON_ASSERT(g_overlay_present_calls == 2 && g_orig_present_calls == 2);
    GLUON_ASSERT(!gluon_metal3_start_steam_hooks_once());
}

int main(void) {
    @autoreleasepool {
        GLUON_RUN_TEST(test_objc_hook_hierarchy_top_down);
        GLUON_RUN_TEST(test_objc_hook_hierarchy_bottom_up);
        GLUON_RUN_TEST(test_objc_hook_registry_full);
        GLUON_RUN_TEST(test_objc_hook_missing_selector_touches_nothing);
        GLUON_RUN_TEST(test_objc_hook_calls_the_imp_it_replaced);
        GLUON_RUN_TEST(test_objc_hook_hooks_a_method_added_meanwhile);
        GLUON_RUN_TEST(test_metal4_hooks_only_complete_drawables);
        GLUON_RUN_TEST(test_encoder_hooks_substitute_for_tracked_encoders);
        GLUON_RUN_TEST(test_encoder_hook_below_unhooked_override);
        GLUON_RUN_TEST(test_metal3_skip_reasons);
        GLUON_RUN_TEST(test_metal3_trigger_starts_steam_hooks_on_the_first_present);
        printf("overlay_objc_test: %d passed\n", g_gluon_tests_run);
    }
    return 0;
}
