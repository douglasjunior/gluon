#import "objc_hook.h"
#import "overlay_limits.h"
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
        if (entry != NULL && (entry->installed_mask & (1U << slot_idx)) != 0) {
            IMP imp = (IMP)atomic_load_explicit(&entry->orig_imps[slot_idx], memory_order_acquire);
            if (imp != NULL) return imp;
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
                                   PreparedHookSlot *prep, GluonClassHookEntry *slot,
                                   SEL *out_fail_sel, const char **out_reason) {
    for (size_t i = 0; i < count; i++) {
        size_t sidx = specs[i].slot_idx;
        atomic_store_explicit(&slot->orig_imps[sidx], (uintptr_t)prep[i].orig_imp, memory_order_release);
        if (!prep[i].needs_install) continue;
        prep[i].hook_imp = specs[i].make_imp(specs[i].sel, &slot->orig_imps[sidx]);
        if (prep[i].hook_imp == NULL) {
            for (size_t j = 0; j < i; j++) {
                if (prep[j].hook_imp != NULL) {
                    imp_removeBlock(prep[j].hook_imp);
                    prep[j].hook_imp = NULL;
                }
            }
            for (size_t j = 0; j < count; j++) {
                atomic_store_explicit(&slot->orig_imps[specs[j].slot_idx], 0, memory_order_release);
            }
            *out_fail_sel = specs[i].sel;
            *out_reason = "hook creation failed";
            return false;
        }
    }
    return true;
}

static void abort_uninstalled_slots(const GluonObjcClassHookSpec *specs, size_t start_idx, size_t count,
                                    PreparedHookSlot *prep, GluonClassHookEntry *slot, uint32_t installed) {
    for (size_t j = start_idx; j < count; j++) {
        if (prep[j].hook_imp != NULL) {
            imp_removeBlock(prep[j].hook_imp);
            prep[j].hook_imp = NULL;
        }
        atomic_store_explicit(&slot->orig_imps[specs[j].slot_idx], 0, memory_order_release);
    }
    slot->installed_mask = installed;
    slot->outcome = (installed == 0) ? GLUON_CLASS_HOOK_FAILED : GLUON_CLASS_HOOK_PARTIAL;
}

static bool commit_prepared_slots(Class cls, const GluonObjcClassHookSpec *specs, size_t count,
                                  PreparedHookSlot *prep, GluonClassHookEntry *slot) {
    uint32_t installed = 0;
    for (size_t i = 0; i < count; i++) {
        size_t sidx = specs[i].slot_idx;
        if (!prep[i].needs_install) {
            installed |= (1U << sidx);
            continue;
        }
        if (prep[i].inherited) {
            if (!class_addMethod(cls, specs[i].sel, prep[i].hook_imp, prep[i].types)) {
                Method own = class_getInstanceMethod(cls, specs[i].sel);
                if (own == NULL) {
                    gluon_overlay_log("objc_hook: class_addMethod failed for %s.%s",
                                      class_getName(cls), sel_getName(specs[i].sel));
                    abort_uninstalled_slots(specs, i, count, prep, slot, installed);
                    return false;
                }
                IMP prev = method_setImplementation(own, prep[i].hook_imp);
                if (prev != NULL && prev != prep[i].orig_imp) {
                    atomic_store_explicit(&slot->orig_imps[sidx], (uintptr_t)prev, memory_order_release);
                    gluon_overlay_log("objc_hook: chained concurrent override on %s.%s",
                                      class_getName(cls), sel_getName(specs[i].sel));
                }
            }
        } else {
            IMP prev = method_setImplementation(prep[i].method, prep[i].hook_imp);
            if (prev != NULL && prev != prep[i].orig_imp) {
                atomic_store_explicit(&slot->orig_imps[sidx], (uintptr_t)prev, memory_order_release);
                gluon_overlay_log("objc_hook: chained concurrent swizzle on %s.%s",
                                  class_getName(cls), sel_getName(specs[i].sel));
            }
        }
        installed |= (1U << sidx);
    }
    slot->installed_mask = installed;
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
    if (!prepare_slots_readonly(table, cls, specs, count, prep, &fail_sel, &reason)) {
        GluonClassHookEntry *failed_slot = gluon_class_hook_insert(table, (__bridge const void *)cls, out_overflow);
        if (failed_slot != NULL) failed_slot->outcome = GLUON_CLASS_HOOK_FAILED;
        gluon_overlay_log("objc_hook: cannot hook %s (%s: %s)",
                          class_getName(cls), reason, fail_sel ? sel_getName(fail_sel) : "(null)");
        return false;
    }

    GluonClassHookEntry *slot = gluon_class_hook_insert(table, (__bridge const void *)cls, out_overflow);
    if (slot == NULL) return false;
    if (!allocate_prepared_imps(specs, count, prep, slot, &fail_sel, &reason)) {
        slot->outcome = GLUON_CLASS_HOOK_FAILED;
        gluon_overlay_log("objc_hook: cannot hook %s (%s: %s)",
                          class_getName(cls), reason, fail_sel ? sel_getName(fail_sel) : "(null)");
        return false;
    }
    return commit_prepared_slots(cls, specs, count, prep, slot);
}

bool gluon_objc_ensure_class_hooked(GluonClassHookRegistry *reg, Class cls,
                                    const GluonObjcClassHookSpec *specs, size_t count) {
    if (!reg || cls == Nil || !reg->storage || reg->capacity == 0) return false;

    const void *cls_ptr = (__bridge const void *)cls;
    size_t published = atomic_load_explicit(&reg->published_count, memory_order_acquire);
    GluonClassHookOutcome cached = GLUON_CLASS_HOOK_UNDECIDED;
    if (gluon_class_hook_lookup_published(reg->storage, published, cls_ptr, &cached)) {
        return cached == GLUON_CLASS_HOOK_OK;
    }
    if (published >= reg->capacity) {
        gluon_overlay_log_overflow_once(&reg->logged_full, reg->label, reg->capacity);
        return false;
    }

    os_unfair_lock_lock(&reg->lock);
    if (reg->table.entries == NULL) {
        gluon_class_hook_table_init(&reg->table, reg->storage, reg->capacity);
    }
    bool overflow = false;
    bool ok = gluon_objc_hook_class_slots_all(&reg->table, cls, specs, count, &overflow);
    atomic_store_explicit(&reg->published_count, reg->table.count, memory_order_release);
    os_unfair_lock_unlock(&reg->lock);
    if (overflow) {
        gluon_overlay_log_overflow_once(&reg->logged_full, reg->label, reg->capacity);
    }
    return ok;
}
