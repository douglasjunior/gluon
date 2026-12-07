#import "../class_hook_table.h"
#import "../metal3_trigger.h"
#import "../metal3_trigger_state.h"
#import "../objc_hook.h"
#import "../overlay_limits.h"

#import <Foundation/Foundation.h>
#import <assert.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdio.h>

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
- (int)methodA { return 11; }
@end

@interface FakeGrandSub : FakeSub
@end
@implementation FakeGrandSub
@end

static GluonClassHookEntry g_hier_storage[GLUON_MAX_HOOKED_CLASSES];
static GluonClassHookTable g_hier_table;
static os_unfair_lock g_hier_lock = OS_UNFAIR_LOCK_INIT;
static atomic_size_t g_hier_count = 0;

static int hooked_method_a(id self, SEL _cmd)
{
    g_base_hook_calls++;
    IMP orig = gluon_objc_table_lookup(&g_hier_table, &g_hier_count, &g_hier_lock, object_getClass(self), 0);
    assert(orig != NULL);
    return ((int (*)(id, SEL))orig)(self, _cmd) + 100;
}

static int hooked_method_b(id self, SEL _cmd)
{
    g_base_hook_calls++;
    IMP orig = gluon_objc_table_lookup(&g_hier_table, &g_hier_count, &g_hier_lock, object_getClass(self), 1);
    assert(orig != NULL);
    return ((int (*)(id, SEL))orig)(self, _cmd) + 200;
}

static void hook_hierarchy_class(Class cls)
{
    bool overflow = false;
    GluonClassHookEntry *slot = gluon_class_hook_insert(&g_hier_table, (__bridge const void *)cls, &overflow);
    assert(slot != NULL && !overflow);
    assert(gluon_objc_hook_table_slot(&g_hier_table, cls, @selector(methodA), (IMP)hooked_method_a, slot, 0));
    assert(gluon_objc_hook_table_slot(&g_hier_table, cls, @selector(methodB), (IMP)hooked_method_b, slot, 1));
    atomic_store_explicit(&g_hier_count, g_hier_table.count, memory_order_release);
}

static void test_objc_hook_and_table(void)
{
    gluon_class_hook_table_init(&g_hier_table, g_hier_storage, GLUON_MAX_HOOKED_CLASSES);
    g_base_hook_calls = 0;

    /* Hook Base -> Sub (overrides methodA, inherits methodB) -> GrandSub (inherits both). */
    hook_hierarchy_class([FakeBase class]);
    hook_hierarchy_class([FakeSub class]);
    hook_hierarchy_class([FakeGrandSub class]);

    FakeBase *base = [[FakeBase alloc] init];
    FakeSub *sub = [[FakeSub alloc] init];
    FakeGrandSub *grand = [[FakeGrandSub alloc] init];

    assert([base methodA] == 110);
    assert([base methodB] == 220);
    assert([sub methodA] == 111);
    assert([sub methodB] == 220);
    assert([grand methodA] == 111);
    assert([grand methodB] == 220);
    assert(g_base_hook_calls == 6);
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
    assert(g_replaced_prev_imp != NULL);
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
        assert(gluon_metal3_run_trigger(g_test_cb_cls, g_test_init_imp, g_test_hook_sel,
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

static void test_metal3_exchange_and_replace(void)
{
    /* 1. Exchange mode */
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
    assert(g_test_mode == GLUON_METAL3_HOOK_EXCHANGED);
    assert(g_overlay_present_calls == 1 && g_orig_present_calls == 1);
    [cb_ex presentDrawable:nil];
    assert(g_overlay_present_calls == 2 && g_orig_present_calls == 2);

    /* 2. Replace-and-chain mode (would recurse infinitely without mode detection) */
    g_replaced_present_calls = 0;
    g_replaced_orig_calls = 0;
    g_replaced_prev_imp = NULL;
    g_test_triggered = false;
    g_test_steam_imp = NULL;
    g_test_mode = GLUON_METAL3_HOOK_NONE;
    g_test_cb_cls = [FakeCmdBufReplace class];

    Method m_init_rp = class_getInstanceMethod([FakeSteamAppReplace class], @selector(init));
    Method m_hook_rp = class_getInstanceMethod([FakeSteamAppReplace class], g_test_hook_sel);
    method_exchangeImplementations(m_init_rp, m_hook_rp);
    g_test_init_imp = method_getImplementation(class_getInstanceMethod([FakeSteamAppReplace class], @selector(init)));

    Method m_pres_rp = class_getInstanceMethod(g_test_cb_cls, @selector(presentDrawable:));
    g_test_hook_orig_imp = method_setImplementation(m_pres_rp, (IMP)test_pre_present_hook);

    FakeCmdBufReplace *cb_rp = [[FakeCmdBufReplace alloc] init];
    [cb_rp presentDrawable:nil];
    assert(g_test_mode == GLUON_METAL3_HOOK_REPLACED);
    assert(g_replaced_present_calls == 1 && g_replaced_orig_calls == 1);
    [cb_rp presentDrawable:nil];
    assert(g_replaced_present_calls == 2 && g_replaced_orig_calls == 2);
}

int main(void)
{
    @autoreleasepool {
        test_objc_hook_and_table();
        test_metal3_exchange_and_replace();
        puts("overlay_objc_test: all assertions passed");
    }
    return 0;
}
