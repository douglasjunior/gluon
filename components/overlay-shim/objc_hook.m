#import "objc_hook.h"
#import "overlay_log.h"

#import <assert.h>

/* Installs hook as cls's own implementation of m's selector; *orig_slot already holds the IMP the hook calls. A method
 * cls only inherits is added to cls, so the superclass keeps its own. Otherwise cls's method is replaced and the slot
 * gets the IMP actually replaced, which differs only if another thread changed the method meanwhile. When that IMP is
 * the hook itself, another thread installed it first and the slot already holds the original: storing the hook there
 * would make it call itself. */
static void install_hook(Class cls, Method m, IMP hook, _Atomic(uintptr_t) *orig_slot) {
    SEL sel = method_getName(m);
    if (class_addMethod(cls, sel, hook, method_getTypeEncoding(m))) return;
    IMP replaced = method_setImplementation(class_getInstanceMethod(cls, sel), hook);
    if (replaced != hook) atomic_store_explicit(orig_slot, (uintptr_t)replaced, memory_order_release);
}

bool gluon_objc_hook_method(Class cls, SEL sel, IMP hook_imp, _Atomic(uintptr_t) *out_orig) {
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) {
        gluon_overlay_log("objc_hook: %s does not respond to %s", class_getName(cls), sel_getName(sel));
        return false;
    }
    IMP orig = method_getImplementation(m);
    if (orig == hook_imp) return true;
    atomic_store_explicit(out_orig, (uintptr_t)orig, memory_order_release);
    install_hook(cls, m, hook_imp, out_orig);
    return true;
}

typedef struct {
    Method method;
    IMP orig;
    bool covered; /* an ancestor's hook already runs for cls */
} ResolvedSelector;

static const GluonClassHookEntry *find_entry(const GluonClassHookRegistry *reg, size_t count, const void *cls) {
    for (size_t i = 0; i < count; i++) {
        if (reg->entries[i].cls == cls) return &reg->entries[i];
    }
    return NULL;
}

/* When cls inherits m from a class hooked here, that class's hook already runs for cls; returns the original IMP the
 * hook calls, or NULL when no such class exists. */
static IMP ancestor_hook_orig(const GluonClassHookRegistry *reg, size_t count, Class cls, Method m, size_t idx) {
    SEL sel = method_getName(m);
    for (Class c = class_getSuperclass(cls); c != Nil && class_getInstanceMethod(c, sel) == m;
         c = class_getSuperclass(c)) {
        const GluonClassHookEntry *entry = find_entry(reg, count, (__bridge const void *)c);
        if (entry != NULL && entry->hooked) {
            return (IMP)atomic_load_explicit(&entry->orig_imps[idx], memory_order_acquire);
        }
    }
    return NULL;
}

static bool resolve_selectors(const GluonClassHookRegistry *reg, size_t count, Class cls,
                              const GluonObjcClassHookSpec *specs, size_t spec_count, ResolvedSelector *out) {
    Class super_cls = class_getSuperclass(cls);
    for (size_t i = 0; i < spec_count; i++) {
        Method m = class_getInstanceMethod(cls, specs[i].sel);
        if (m == NULL) {
            gluon_overlay_log("objc_hook: cannot hook %s (missing %s)", class_getName(cls), sel_getName(specs[i].sel));
            return false;
        }
        bool inherited = super_cls != Nil && class_getInstanceMethod(super_cls, specs[i].sel) == m;
        IMP ancestor_orig = inherited ? ancestor_hook_orig(reg, count, cls, m, i) : NULL;
        out[i] = (ResolvedSelector){
            .method = m,
            .orig = ancestor_orig != NULL ? ancestor_orig : method_getImplementation(m),
            .covered = ancestor_orig != NULL,
        };
    }
    return true;
}

static void install_hooks(Class cls, const GluonObjcClassHookSpec *specs, size_t count,
                          const ResolvedSelector *resolved, GluonClassHookEntry *entry) {
    for (size_t i = 0; i < count; i++) {
        atomic_store_explicit(&entry->orig_imps[i], (uintptr_t)resolved[i].orig, memory_order_release);
    }
    for (size_t i = 0; i < count; i++) {
        if (resolved[i].covered) continue;
        install_hook(cls, resolved[i].method, specs[i].make_imp(specs[i].sel, &entry->orig_imps[i]),
                     &entry->orig_imps[i]);
    }
}

bool gluon_objc_hook_class(GluonClassHookRegistry *reg, Class cls, const GluonObjcClassHookSpec *specs, size_t count) {
    assert(count <= GLUON_MAX_CLASS_HOOK_SELECTORS);
    const void *key = (__bridge const void *)cls;

    size_t published = atomic_load_explicit(&reg->count, memory_order_acquire);
    const GluonClassHookEntry *seen = find_entry(reg, published, key);
    if (seen != NULL) return seen->hooked;
    if (published == GLUON_MAX_HOOKED_CLASSES) {
        gluon_overlay_log_overflow_once(&reg->logged_full, reg->label, GLUON_MAX_HOOKED_CLASSES,
                                        "other classes are not hooked");
        return false;
    }

    os_unfair_lock_lock(&reg->lock);
    size_t n = atomic_load_explicit(&reg->count, memory_order_relaxed);
    seen = find_entry(reg, n, key);
    bool hooked = false;
    if (seen != NULL) {
        hooked = seen->hooked;
    } else if (n < GLUON_MAX_HOOKED_CLASSES) {
        GluonClassHookEntry *entry = &reg->entries[n];
        ResolvedSelector resolved[GLUON_MAX_CLASS_HOOK_SELECTORS];
        entry->cls = key;
        entry->hooked = resolve_selectors(reg, n, cls, specs, count, resolved);
        if (entry->hooked) install_hooks(cls, specs, count, resolved, entry);
        hooked = entry->hooked;
        atomic_store_explicit(&reg->count, n + 1, memory_order_release);
    }
    os_unfair_lock_unlock(&reg->lock);
    return hooked;
}
