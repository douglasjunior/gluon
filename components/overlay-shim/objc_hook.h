#ifndef GLUON_OBJC_HOOK_H
#define GLUON_OBJC_HOOK_H

#import "class_hook_table.h"

#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdbool.h>
#import <stddef.h>
#import <stdint.h>

typedef IMP (*GluonObjcMakeHookImp)(SEL sel, const _Atomic(uintptr_t) *orig_slot);

typedef struct {
    SEL sel;
    GluonObjcMakeHookImp make_imp;
    size_t slot_idx;
} GluonObjcClassHookSpec;

typedef struct {
    GluonClassHookTable table;
    GluonClassHookEntry *storage;
    size_t capacity;
    atomic_size_t published_count;
    atomic_bool logged_full;
    os_unfair_lock lock;
    const char *label;
} GluonClassHookRegistry;

/* Installs hook_imp on (cls, sel) and stores previous IMP in *out_orig. No-op if already hooked. */
bool gluon_objc_hook_atomic(Class cls, SEL sel, IMP hook_imp, _Atomic(uintptr_t) *out_orig);

/* Prepares and installs all specs for cls, recording the outcome (OK, PARTIAL, or FAILED) in
 * table so every class is decided and logged at most once. Never mutates cls before all selectors
 * and hook IMPs are resolved, chains any concurrent swizzle returned by method_setImplementation,
 * and never frees or overwrites an IMP that may already be live. Callers must treat any non-OK
 * outcome (false return) as unhooked/passthrough-only and must not record state that relies on
 * all slots being hooked. */
bool gluon_objc_hook_class_slots_all(GluonClassHookTable *table, Class cls,
                                     const GluonObjcClassHookSpec *specs, size_t count,
                                     bool *out_overflow);

/* Lock-free fast-path lookup + locked installation + once-only overflow logging for a class
 * hook registry. Returns true iff cls is hooked with GLUON_CLASS_HOOK_OK. */
bool gluon_objc_ensure_class_hooked(GluonClassHookRegistry *reg, Class cls,
                                    const GluonObjcClassHookSpec *specs, size_t count);

#endif
