#import "../class_hook_table.h"
#import "../metal3_trigger.h"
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

@interface FakeBase : NSObject
- (int)testValue;
@end
@implementation FakeBase
- (int)testValue { return 10; }
@end

@interface FakeSub : FakeBase
@end
@implementation FakeSub
@end

static int hooked_test_value(id self, SEL _cmd)
{
    g_base_hook_calls++;
    (void)_cmd;
    (void)self;
    return 42;
}

@interface FakeCmdBuf : NSObject
- (void)presentDrawable:(id)drawable;
@end

@implementation FakeCmdBuf
- (void)presentDrawable:(id)drawable
{
    (void)drawable;
    g_orig_present_calls++;
}
@end

static void fake_steamoverlay_present_drawable(id self, SEL _cmd, id drawable)
{
    (void)_cmd;
    g_overlay_present_calls++;
    /* After method_exchangeImplementations, steamoverlay_presentDrawable: holds the original IMP. */
    SEL orig_sel = sel_registerName("steamoverlay_presentDrawable:");
    IMP orig_imp = method_getImplementation(class_getInstanceMethod(object_getClass(self), orig_sel));
    if (orig_imp != NULL) {
        ((void (*)(id, SEL, id))orig_imp)(self, orig_sel, drawable);
    }
}

@interface FakeSteamApp : NSObject
- (instancetype)steammetalhook_init;
@end

@implementation FakeSteamApp
- (instancetype)steammetalhook_init
{
    SEL present_sel = @selector(presentDrawable:);
    SEL overlay_sel = sel_registerName("steamoverlay_presentDrawable:");
    Method m1 = class_getInstanceMethod([FakeCmdBuf class], present_sel);
    class_addMethod([FakeCmdBuf class], overlay_sel, (IMP)fake_steamoverlay_present_drawable,
                    method_getTypeEncoding(m1));
    Method m2 = class_getInstanceMethod([FakeCmdBuf class], overlay_sel);
    method_exchangeImplementations(m1, m2);
    return self;
}
@end

static void test_objc_hook_and_table(void)
{
    GluonClassHookEntry storage[GLUON_MAX_HOOKED_CLASSES];
    GluonClassHookTable table;
    gluon_class_hook_table_init(&table, storage, GLUON_MAX_HOOKED_CLASSES);
    os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    atomic_size_t count = 0;

    bool overflow = false;
    GluonClassHookEntry *entry = gluon_class_hook_insert(&table, (__bridge const void *)[FakeBase class], &overflow);
    assert(entry != NULL && !overflow);
    atomic_store_explicit(&count, table.count, memory_order_release);

    assert(gluon_objc_hook_store([FakeBase class], @selector(testValue), (IMP)hooked_test_value,
                                 (IMP *)&entry->orig_imps[0]));
    IMP direct = gluon_objc_table_lookup(&table, &count, &lock, [FakeBase class], 0);
    IMP sub = gluon_objc_table_lookup(&table, &count, &lock, [FakeSub class], 0);
    assert(direct != NULL && direct == sub);

    FakeSub *obj = [[FakeSub alloc] init];
    assert([obj testValue] == 42 && g_base_hook_calls == 1);
    assert(((int (*)(id, SEL))sub)(obj, @selector(testValue)) == 10);
}

static void test_metal3_swizzle_exchange(void)
{
    g_orig_present_calls = 0;
    g_overlay_present_calls = 0;

    /* Mirror gameoverlayrenderer.dylib: swizzle -[FakeSteamApp init] with steammetalhook_init. */
    Method m_init = class_getInstanceMethod([FakeSteamApp class], @selector(init));
    Method m_hook = class_getInstanceMethod([FakeSteamApp class], @selector(steammetalhook_init));
    method_exchangeImplementations(m_init, m_hook);

    assert(gluon_overlay_metal3_trigger_for_test([FakeCmdBuf class], [FakeSteamApp class]));

    FakeCmdBuf *cb = [[FakeCmdBuf alloc] init];
    [cb presentDrawable:nil];
    assert(g_overlay_present_calls == 1 && g_orig_present_calls == 1);

    [cb presentDrawable:nil];
    assert(g_overlay_present_calls == 2 && g_orig_present_calls == 2);
}

int main(void)
{
    @autoreleasepool {
        test_objc_hook_and_table();
        test_metal3_swizzle_exchange();
        puts("overlay_objc_test: all assertions passed");
    }
    return 0;
}
