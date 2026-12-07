#import "objc_hook.h"
#import "overlay_log.h"

bool gluon_objc_hook_atomic(Class cls, SEL sel, IMP hook_imp, _Atomic(uintptr_t) *out_orig) {
    if (cls == Nil || sel == NULL || hook_imp == NULL || out_orig == NULL) return false;
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) {
        gluon_overlay_log("objc_hook: %s does not respond to %s", class_getName(cls), sel_getName(sel));
        return false;
    }
    IMP orig = method_getImplementation(m);
    if (orig == hook_imp) return true;
    atomic_store_explicit(out_orig, (uintptr_t)orig, memory_order_release);
    if (!class_addMethod(cls, sel, hook_imp, method_getTypeEncoding(m))) {
        method_setImplementation(m, hook_imp);
    }
    return true;
}

static IMP find_inherited_hooked_orig_imp(const GluonClassHookTable *table, Class cls, SEL sel,
                                          Method resolved_m, size_t slot_idx) {
    if (!table || cls == Nil || sel == NULL || resolved_m == NULL || slot_idx >= GLUON_MAX_CLASS_HOOK_SLOTS) {
        return NULL;
    }
    for (Class c = class_getSuperclass(cls); c != Nil; c = class_getSuperclass(c)) {
        if (class_getInstanceMethod(c, sel) != resolved_m) break;
        GluonClassHookEntry *entry = gluon_class_hook_find_exact(table, (__bridge const void *)c);
        if (entry != NULL && entry->orig_imps[slot_idx] != NULL) {
            return (IMP)entry->orig_imps[slot_idx];
        }
    }
    return NULL;
}

static bool hook_class_slot_impl(const GluonClassHookTable *table, Class cls, SEL sel,
                                 GluonObjcMakeHookImp make_imp, GluonClassHookEntry *slot,
                                 size_t slot_idx, IMP *out_installed_imp) {
    if (out_installed_imp) *out_installed_imp = NULL;
    if (cls == Nil || sel == NULL || make_imp == NULL || slot == NULL || slot_idx >= GLUON_MAX_CLASS_HOOK_SLOTS) {
        return false;
    }
    if (slot->orig_imps[slot_idx] != NULL) return true;

    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) {
        gluon_overlay_log("objc_hook: %s missing method %s", class_getName(cls), sel_getName(sel));
        return false;
    }

    Class super_cls = class_getSuperclass(cls);
    Method super_m = (super_cls != Nil) ? class_getInstanceMethod(super_cls, sel) : NULL;
    bool inherited = (super_m != NULL && m == super_m);

    if (inherited) {
        IMP ancestor_orig = find_inherited_hooked_orig_imp(table, cls, sel, m, slot_idx);
        if (ancestor_orig != NULL) {
            slot->orig_imps[slot_idx] = (void *)ancestor_orig;
            return true;
        }
    }

    IMP orig = method_getImplementation(m);
    if (orig == NULL) {
        gluon_overlay_log("objc_hook: %s.%s has NULL IMP", class_getName(cls), sel_getName(sel));
        return false;
    }
    IMP hook_imp = make_imp(sel, orig);
    if (hook_imp == NULL) {
        gluon_overlay_log("objc_hook: failed to create hook IMP for %s.%s", class_getName(cls), sel_getName(sel));
        return false;
    }

    if (inherited) {
        if (!class_addMethod(cls, sel, hook_imp, method_getTypeEncoding(m))) {
            gluon_overlay_log("objc_hook: class_addMethod failed for %s.%s", class_getName(cls), sel_getName(sel));
            imp_removeBlock(hook_imp);
            return false;
        }
    } else {
        method_setImplementation(m, hook_imp);
    }
    slot->orig_imps[slot_idx] = (void *)orig;
    if (out_installed_imp) *out_installed_imp = hook_imp;
    return true;
}

bool gluon_objc_hook_class_slot(const GluonClassHookTable *table, Class cls, SEL sel,
                                GluonObjcMakeHookImp make_imp,
                                GluonClassHookEntry *slot, size_t slot_idx) {
    return hook_class_slot_impl(table, cls, sel, make_imp, slot, slot_idx, NULL);
}

static void rollback_class_slots(Class cls, const GluonObjcClassHookSpec *specs, const IMP *installed_imps,
                                 GluonClassHookEntry *slot, size_t count) {
    for (size_t j = 0; j < count; j++) {
        size_t sidx = specs[j].slot_idx;
        if (installed_imps[j] != NULL) {
            Method m = class_getInstanceMethod(cls, specs[j].sel);
            if (m != NULL && slot->orig_imps[sidx] != NULL) {
                method_setImplementation(m, (IMP)slot->orig_imps[sidx]);
            }
            imp_removeBlock(installed_imps[j]);
        }
        slot->orig_imps[sidx] = NULL;
    }
}

bool gluon_objc_hook_class_slots_all(GluonClassHookTable *table, Class cls,
                                     const GluonObjcClassHookSpec *specs, size_t count,
                                     bool *out_overflow) {
    if (out_overflow) *out_overflow = false;
    if (!table || cls == Nil || !specs || count == 0 || count > GLUON_MAX_CLASS_HOOK_SLOTS) return false;
    if (gluon_class_hook_find_exact(table, (__bridge const void *)cls) != NULL) return true;

    GluonClassHookEntry *slot = gluon_class_hook_insert(table, (__bridge const void *)cls, out_overflow);
    if (slot == NULL) return false;

    IMP installed_imps[GLUON_MAX_CLASS_HOOK_SLOTS] = {NULL};
    for (size_t i = 0; i < count; i++) {
        if (!hook_class_slot_impl(table, cls, specs[i].sel, specs[i].make_imp, slot,
                                  specs[i].slot_idx, &installed_imps[i])) {
            rollback_class_slots(cls, specs, installed_imps, slot, i);
            gluon_class_hook_remove_last(table, (__bridge const void *)cls);
            gluon_overlay_log("objc_hook: rolled back %s after hook failure on %s",
                              class_getName(cls), specs[i].sel ? sel_getName(specs[i].sel) : "(null)");
            return false;
        }
    }
    return true;
}
