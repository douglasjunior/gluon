#ifndef GLUON_OBJC_HOOK_H
#define GLUON_OBJC_HOOK_H

#import "class_hook_table.h"

#import <objc/runtime.h>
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

/* Installs hook_imp on (cls, sel) and stores previous IMP in *out_orig. No-op if already hooked. */
bool gluon_objc_hook_atomic(Class cls, SEL sel, IMP hook_imp, _Atomic(uintptr_t) *out_orig);

/* Prepares and installs all specs for cls, recording the outcome (OK, PARTIAL, or FAILED) in
 * table so every class is decided and logged at most once. Never mutates cls before all selectors
 * and hook IMPs are resolved, detects concurrent swizzlers at commit, and never frees or
 * overwrites an IMP that may already be live. */
bool gluon_objc_hook_class_slots_all(GluonClassHookTable *table, Class cls,
                                     const GluonObjcClassHookSpec *specs, size_t count,
                                     bool *out_overflow);

#endif
