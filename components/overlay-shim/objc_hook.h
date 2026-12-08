#ifndef GLUON_OBJC_HOOK_H
#define GLUON_OBJC_HOOK_H

#import "overlay_limits.h"

#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdbool.h>
#import <stddef.h>
#import <stdint.h>

/* Replaces -[cls sel] with hook_imp and stores the previous IMP in *out_orig before the hook can run. A method that
 * cls only inherits is added to cls, so the superclass keeps its own implementation. Returns true when the hook is in
 * place, also when it already was. */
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

/* Hooks every spec on cls the first time cls is seen and remembers the result. Returns true only when all of them are
 * hooked; on false the caller must treat cls as unhooked. A selector cls inherits from a class already hooked here is
 * left alone, because the ancestor's hook already runs for it.
 *
 * Every method is resolved before anything is changed, so a class missing a selector is never touched. Installing can
 * only fail if another thread adds one of the methods to cls at the same moment; the hooks already installed then
 * stay and keep calling the original, and cls is reported as unhooked. */
bool gluon_objc_hook_class(GluonClassHookRegistry *reg, Class cls, const GluonObjcClassHookSpec *specs, size_t count);

#endif
