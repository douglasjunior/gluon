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

bool gluon_objc_hook_class_slot(const GluonClassHookTable *table, Class cls, SEL sel,
                                GluonObjcMakeHookImp make_imp,
                                GluonClassHookEntry *slot, size_t slot_idx) {
    if (cls == Nil || sel == NULL || make_imp == NULL || slot == NULL || slot_idx >= GLUON_MAX_CLASS_HOOK_SLOTS) {
        return false;
    }
    if (slot->orig_imps[slot_idx] != NULL) return true;

    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) return false;

    Class super_cls = class_getSuperclass(cls);
    Method super_m = (super_cls != Nil) ? class_getInstanceMethod(super_cls, sel) : NULL;
    bool inherited = (super_m != NULL && m == super_m);

    if (inherited) {
        IMP ancestor_orig = find_superclass_orig_imp(table, cls, slot_idx);
        if (ancestor_orig != NULL) {
            slot->orig_imps[slot_idx] = (void *)ancestor_orig;
            return true;
        }
    }

    IMP orig = method_getImplementation(m);
    if (orig == NULL) return false;
    IMP hook_imp = make_imp(sel, orig);
    if (hook_imp == NULL) return false;

    slot->orig_imps[slot_idx] = (void *)orig;
    if (inherited) {
        class_addMethod(cls, sel, hook_imp, method_getTypeEncoding(m));
    } else {
        method_setImplementation(m, hook_imp);
    }
    return true;
}
