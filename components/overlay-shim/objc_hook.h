#ifndef GLUON_OBJC_HOOK_H
#define GLUON_OBJC_HOOK_H

#import "overlay_limits.h"

#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdbool.h>
#import <stddef.h>
#import <stdint.h>

/* Replaces -[cls sel] with hook_imp and stores the previous IMP in *out_orig, before the hook can run, so the hook
 * calls it without checking. A method cls only inherits is added to cls, so the superclass keeps its own
 * implementation. Returns true when the hook is in place, also when it already was. */
bool gluon_objc_hook_method(Class cls, SEL sel, IMP hook_imp, _Atomic(uintptr_t) *out_orig);

/* Per-class hooks for objects whose concrete class is only known at run time (drawables, render encoders): every class
 * seen gets the same selectors hooked once, each with its own original IMPs. */

enum { GLUON_MAX_CLASS_HOOK_SELECTORS = 4 };

/* Builds the hook for sel. The hook calls the original IMP it loads from *orig_slot. */
typedef IMP (*GluonObjcMakeHookImp)(SEL sel, const _Atomic(uintptr_t) *orig_slot);

typedef struct {
    SEL sel;
    GluonObjcMakeHookImp make_imp;
} GluonObjcClassHookSpec;

typedef struct {
    const void *cls;
    bool hooked;
    _Atomic(uintptr_t) orig_imps[GLUON_MAX_CLASS_HOOK_SELECTORS];
} GluonClassHookEntry;

/* Entries are appended under lock and published by count, so the per-call lookup needs no lock. */
typedef struct {
    GluonClassHookEntry entries[GLUON_MAX_HOOKED_CLASSES];
    atomic_size_t count;
    atomic_bool logged_full;
    os_unfair_lock lock;
    const char *label;
} GluonClassHookRegistry;

#define GLUON_CLASS_HOOK_REGISTRY_INIT(label_) {.lock = OS_UNFAIR_LOCK_INIT, .label = (label_)}

/* Hooks every spec on cls the first time cls is seen and remembers the result: true when cls has all the selectors and
 * is hooked, false (nothing changed) when one is missing or the registry is full. As with gluon_objc_hook_method, each
 * original is stored before its hook can run. A selector cls inherits from a class already hooked here is left alone,
 * because the ancestor's hook already runs for it. */
bool gluon_objc_hook_class(GluonClassHookRegistry *reg, Class cls, const GluonObjcClassHookSpec *specs, size_t count);

#endif
