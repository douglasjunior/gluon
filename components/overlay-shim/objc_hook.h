#ifndef GLUON_OBJC_HOOK_H
#define GLUON_OBJC_HOOK_H

#import "class_hook_table.h"

#import <objc/runtime.h>
#import <stdatomic.h>
#import <stdbool.h>
#import <stddef.h>
#import <stdint.h>

typedef IMP (*GluonObjcMakeHookImp)(SEL sel, IMP orig_imp);

/* Installs hook_imp on (cls, sel) and stores previous IMP in *out_orig. No-op if already hooked. */
bool gluon_objc_hook_atomic(Class cls, SEL sel, IMP hook_imp, _Atomic(uintptr_t) *out_orig);

/* Hooks (cls, sel) with a class-specific IMP produced by make_imp(sel, orig_imp), storing
 * orig_imp in slot->orig_imps[slot_idx]. When cls inherits sel from an already-hooked
 * superclass in table, records the superclass's original IMP without installing a duplicate hook. */
bool gluon_objc_hook_class_slot(const GluonClassHookTable *table, Class cls, SEL sel,
                                GluonObjcMakeHookImp make_imp,
                                GluonClassHookEntry *slot, size_t slot_idx);

#endif
