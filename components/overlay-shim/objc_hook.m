#import "objc_hook.h"
#import "overlay_log.h"

typedef struct {
    Method method;
    IMP orig_imp;
    IMP hook_imp;
    const char *types;
    bool inherited;
    bool needs_install;
} PreparedHookSlot;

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

static bool prepare_slots_readonly(const GluonClassHookTable *table, Class cls,
                                   const GluonObjcClassHookSpec *specs, size_t count,
                                   PreparedHookSlot *prep, SEL *out_fail_sel, const char **out_reason) {
    Class super_cls = class_getSuperclass(cls);
    uint32_t used_slots = 0;

    for (size_t i = 0; i < count; i++) {
        SEL sel = specs[i].sel;
        size_t sidx = specs[i].slot_idx;
        if (sel == NULL || specs[i].make_imp == NULL || sidx >= GLUON_MAX_CLASS_HOOK_SLOTS ||
            (used_slots & (1U << sidx)) != 0) {
            *out_fail_sel = sel;
            *out_reason = "invalid hook spec";
            return false;
        }
        used_slots |= (1U << sidx);

        Method m = class_getInstanceMethod(cls, sel);
        if (m == NULL) {
            *out_fail_sel = sel;
            *out_reason = "missing method";
            return false;
        }
        Method super_m = (super_cls != Nil) ? class_getInstanceMethod(super_cls, sel) : NULL;
        bool inherited = (super_m != NULL && m == super_m);
        if (inherited) {
            IMP ancestor_orig = find_inherited_hooked_orig_imp(table, cls, sel, m, sidx);
            if (ancestor_orig != NULL) {
                prep[i] = (PreparedHookSlot){
                    .method = m, .orig_imp = ancestor_orig, .inherited = true, .needs_install = false,
                };
                continue;
            }
        }
        IMP orig = method_getImplementation(m);
        const char *types = method_getTypeEncoding(m);
        if (orig == NULL || types == NULL) {
            *out_fail_sel = sel;
            *out_reason = (orig == NULL) ? "NULL IMP" : "NULL type encoding";
            return false;
        }
        prep[i] = (PreparedHookSlot){
            .method = m, .orig_imp = orig, .types = types, .inherited = inherited, .needs_install = true,
        };
    }
    return true;
}

static bool allocate_prepared_imps(const GluonObjcClassHookSpec *specs, size_t count,
                                   PreparedHookSlot *prep, SEL *out_fail_sel, const char **out_reason) {
    for (size_t i = 0; i < count; i++) {
        if (!prep[i].needs_install) continue;
        prep[i].hook_imp = specs[i].make_imp(specs[i].sel, prep[i].orig_imp);
        if (prep[i].hook_imp == NULL) {
            for (size_t j = 0; j < i; j++) {
                if (prep[j].hook_imp != NULL) {
                    imp_removeBlock(prep[j].hook_imp);
                    prep[j].hook_imp = NULL;
                }
            }
            *out_fail_sel = specs[i].sel;
            *out_reason = "hook creation failed";
            return false;
        }
    }
    return true;
}

static bool commit_prepared_slots(Class cls, const GluonObjcClassHookSpec *specs, size_t count,
                                  PreparedHookSlot *prep, GluonClassHookEntry *slot) {
    for (size_t i = 0; i < count; i++) {
        size_t sidx = specs[i].slot_idx;
        if (!prep[i].needs_install) {
            slot->orig_imps[sidx] = (void *)prep[i].orig_imp;
            continue;
        }
        if (prep[i].inherited) {
            if (!class_addMethod(cls, specs[i].sel, prep[i].hook_imp, prep[i].types)) {
                gluon_overlay_log("objc_hook: class_addMethod failed for %s.%s",
                                  class_getName(cls), sel_getName(specs[i].sel));
                for (size_t j = i; j < count; j++) {
                    if (prep[j].hook_imp != NULL) imp_removeBlock(prep[j].hook_imp);
                }
                slot->outcome = GLUON_CLASS_HOOK_FAILED;
                return false;
            }
        } else {
            method_setImplementation(prep[i].method, prep[i].hook_imp);
        }
        slot->orig_imps[sidx] = (void *)prep[i].orig_imp;
    }
    slot->outcome = GLUON_CLASS_HOOK_OK;
    return true;
}

bool gluon_objc_hook_class_slots_all(GluonClassHookTable *table, Class cls,
                                     const GluonObjcClassHookSpec *specs, size_t count,
                                     bool *out_overflow) {
    if (out_overflow) *out_overflow = false;
    if (!table || cls == Nil || !specs || count == 0 || count > GLUON_MAX_CLASS_HOOK_SLOTS) return false;

    GluonClassHookEntry *existing = gluon_class_hook_find_exact(table, (__bridge const void *)cls);
    if (existing != NULL) return existing->outcome == GLUON_CLASS_HOOK_OK;
    if (table->count >= table->capacity) {
        if (out_overflow) *out_overflow = true;
        return false;
    }

    PreparedHookSlot prep[GLUON_MAX_CLASS_HOOK_SLOTS] = {{0}};
    SEL fail_sel = NULL;
    const char *reason = "unknown";
    if (!prepare_slots_readonly(table, cls, specs, count, prep, &fail_sel, &reason) ||
        !allocate_prepared_imps(specs, count, prep, &fail_sel, &reason)) {
        GluonClassHookEntry *failed_slot = gluon_class_hook_insert(table, (__bridge const void *)cls, out_overflow);
        if (failed_slot != NULL) failed_slot->outcome = GLUON_CLASS_HOOK_FAILED;
        gluon_overlay_log("objc_hook: cannot hook %s (%s: %s)",
                          class_getName(cls), reason, fail_sel ? sel_getName(fail_sel) : "(null)");
        return false;
    }

    GluonClassHookEntry *slot = gluon_class_hook_insert(table, (__bridge const void *)cls, out_overflow);
    if (slot == NULL) return false;
    return commit_prepared_slots(cls, specs, count, prep, slot);
}
