#import "objc_hook.h"

bool gluon_objc_hook_atomic(Class cls, SEL sel, IMP hook_imp, _Atomic(uintptr_t) *out_orig) {
    if (cls == Nil || sel == NULL || hook_imp == NULL || out_orig == NULL) return false;
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) return false;
    IMP orig = method_getImplementation(m);
    if (orig == hook_imp) return true;
    atomic_store_explicit(out_orig, (uintptr_t)orig, memory_order_release);
    if (!class_addMethod(cls, sel, hook_imp, method_getTypeEncoding(m))) {
        method_setImplementation(m, hook_imp);
    }
    return true;
}

static IMP find_superclass_orig_imp(const GluonClassHookTable *table, Class cls, size_t slot_idx) {
    if (!table || cls == Nil || slot_idx >= GLUON_MAX_CLASS_HOOK_SLOTS) return NULL;
    for (Class c = class_getSuperclass(cls); c != Nil; c = class_getSuperclass(c)) {
        GluonClassHookEntry *entry = gluon_class_hook_find_exact(table, (__bridge const void *)c);
        if (entry != NULL && entry->orig_imps[slot_idx] != NULL) {
            return (IMP)entry->orig_imps[slot_idx];
        }
    }
    return NULL;
}

bool gluon_objc_hook_table_slot(const GluonClassHookTable *table, Class cls, SEL sel, IMP hook_imp,
                                GluonClassHookEntry *slot, size_t slot_idx) {
    if (cls == Nil || sel == NULL || hook_imp == NULL || slot == NULL || slot_idx >= GLUON_MAX_CLASS_HOOK_SLOTS) {
        return false;
    }
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) return false;
    IMP orig = method_getImplementation(m);
    if (orig == hook_imp) {
        IMP inherited = find_superclass_orig_imp(table, cls, slot_idx);
        if (inherited == NULL) return false;
        slot->orig_imps[slot_idx] = (void *)inherited;
        return true;
    }
    slot->orig_imps[slot_idx] = (void *)orig;
    if (!class_addMethod(cls, sel, hook_imp, method_getTypeEncoding(m))) {
        method_setImplementation(m, hook_imp);
    }
    return true;
}

IMP gluon_objc_table_lookup(const GluonClassHookTable *table, const atomic_size_t *atomic_count,
                            os_unfair_lock *lock, Class cls, size_t slot_idx) {
    if (!table || !atomic_count || !lock || cls == Nil || slot_idx >= GLUON_MAX_CLASS_HOOK_SLOTS) return NULL;
    size_t count = atomic_load_explicit(atomic_count, memory_order_acquire);
    if (count == 1 && table->entries[0].cls == (__bridge const void *)cls) {
        return (IMP)table->entries[0].orig_imps[slot_idx];
    }

    os_unfair_lock_lock(lock);
    for (Class c = cls; c != Nil; c = class_getSuperclass(c)) {
        GluonClassHookEntry *entry = gluon_class_hook_find_exact(table, (__bridge const void *)c);
        if (entry != NULL && entry->orig_imps[slot_idx] != NULL) {
            IMP imp = (IMP)entry->orig_imps[slot_idx];
            os_unfair_lock_unlock(lock);
            return imp;
        }
    }
    os_unfair_lock_unlock(lock);
    return NULL;
}
