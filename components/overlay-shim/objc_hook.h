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

/* Non-atomic variant for callers holding a lock or table slot. */
bool gluon_objc_hook_store(Class cls, SEL sel, IMP hook_imp, IMP *out_orig);

/* Walks cls and its superclasses under lock to find the original IMP for slot_idx. */
IMP gluon_objc_table_lookup(const GluonClassHookTable *table, const atomic_size_t *atomic_count,
                            os_unfair_lock *lock, Class cls, size_t slot_idx);

#endif
