#ifndef GLUON_OBJC_HOOK_H
#define GLUON_OBJC_HOOK_H

#import "class_hook_table.h"

#import <objc/runtime.h>
#import <stdatomic.h>
#import <stdbool.h>
#import <stddef.h>
#import <stdint.h>

typedef IMP (*GluonObjcMakeHookImp)(SEL sel, IMP orig_imp);

typedef struct {
    SEL sel;
    GluonObjcMakeHookImp make_imp;
    size_t slot_idx;
} GluonObjcClassHookSpec;

/* Installs hook_imp on (cls, sel) and stores previous IMP in *out_orig. No-op if already hooked. */
bool gluon_objc_hook_atomic(Class cls, SEL sel, IMP hook_imp, _Atomic(uintptr_t) *out_orig);

/* Hooks (cls, sel) with a class-specific IMP produced by make_imp(sel, orig_imp), storing
 * orig_imp in slot->orig_imps[slot_idx]. When cls inherits sel directly from an already-hooked
 * ancestor that defines the same Method, records that ancestor's original IMP without adding a hook. */
bool gluon_objc_hook_class_slot(const GluonClassHookTable *table, Class cls, SEL sel,
                                GluonObjcMakeHookImp make_imp,
                                GluonClassHookEntry *slot, size_t slot_idx);

/* Atomically inserts cls into table and hooks all specs; on any failure rolls back installed
 * hooks and removes cls from table so the class stays unhooked and consistent. */
bool gluon_objc_hook_class_slots_all(GluonClassHookTable *table, Class cls,
                                     const GluonObjcClassHookSpec *specs, size_t count,
                                     bool *out_overflow);

#endif
