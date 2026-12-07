#ifndef GLUON_OBJC_HOOK_H
#define GLUON_OBJC_HOOK_H

#import "class_hook_table.h"

#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdbool.h>
#import <stddef.h>

/* Installs hook_imp on (cls, sel) and stores previous IMP in *out_orig. No-op if already hooked. */
bool gluon_objc_hook_atomic(Class cls, SEL sel, IMP hook_imp, _Atomic(uintptr_t) *out_orig);

/* Hooks (cls, sel) into slot->orig_imps[slot_idx]. If already hooked on a superclass, copies
 * the superclass's recorded original IMP instead of leaving orig_imps[slot_idx] == NULL. */
bool gluon_objc_hook_table_slot(const GluonClassHookTable *table, Class cls, SEL sel, IMP hook_imp,
                                GluonClassHookEntry *slot, size_t slot_idx);

/* Walks cls and its superclasses under lock to find the original IMP for slot_idx. */
IMP gluon_objc_table_lookup(const GluonClassHookTable *table, const atomic_size_t *atomic_count,
                            os_unfair_lock *lock, Class cls, size_t slot_idx);

#endif
