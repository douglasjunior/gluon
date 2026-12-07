#ifndef GLUON_CLASS_HOOK_TABLE_H
#define GLUON_CLASS_HOOK_TABLE_H

#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define GLUON_MAX_CLASS_HOOK_SLOTS 4

typedef enum {
    GLUON_CLASS_HOOK_UNDECIDED = 0,
    GLUON_CLASS_HOOK_OK = 1,
    GLUON_CLASS_HOOK_FAILED = 2,
    GLUON_CLASS_HOOK_PARTIAL = 3,
} GluonClassHookOutcome;

typedef struct {
    const void *cls;
    GluonClassHookOutcome outcome;
    uint32_t installed_mask;
    _Atomic(uintptr_t) orig_imps[GLUON_MAX_CLASS_HOOK_SLOTS];
} GluonClassHookEntry;

typedef struct {
    GluonClassHookEntry *entries;
    size_t capacity;
    size_t count;
} GluonClassHookTable;

static inline void gluon_class_hook_table_init(GluonClassHookTable *t, GluonClassHookEntry *storage, size_t cap) {
    t->entries = storage;
    t->capacity = cap;
    t->count = 0;
}

static inline GluonClassHookEntry *gluon_class_hook_find_exact(const GluonClassHookTable *t, const void *cls) {
    if (!t || !t->entries || !cls) return NULL;
    for (size_t i = 0; i < t->count; i++) {
        if (t->entries[i].cls == cls) return &t->entries[i];
    }
    return NULL;
}

/* Lock-free lookup across published_count entries; returns true when cls is found. */
static inline bool gluon_class_hook_lookup_published(const GluonClassHookEntry *entries, size_t published_count,
                                                     const void *cls, GluonClassHookOutcome *out_outcome) {
    if (!entries || !cls) return false;
    for (size_t i = 0; i < published_count; i++) {
        if (entries[i].cls == cls) {
            if (out_outcome) *out_outcome = entries[i].outcome;
            return true;
        }
    }
    return false;
}

/* Inserts cls if not present. Sets *out_overflow = true when full. */
static inline GluonClassHookEntry *gluon_class_hook_insert(GluonClassHookTable *t, const void *cls,
                                                           bool *out_overflow) {
    if (out_overflow) *out_overflow = false;
    if (!t || !t->entries || !cls) return NULL;
    GluonClassHookEntry *existing = gluon_class_hook_find_exact(t, cls);
    if (existing) return existing;
    if (t->count >= t->capacity) {
        if (out_overflow) *out_overflow = true;
        return NULL;
    }
    GluonClassHookEntry *slot = &t->entries[t->count];
    slot->cls = cls;
    slot->outcome = GLUON_CLASS_HOOK_UNDECIDED;
    slot->installed_mask = 0;
    for (size_t i = 0; i < GLUON_MAX_CLASS_HOOK_SLOTS; i++) atomic_init(&slot->orig_imps[i], 0);
    t->count++;
    return slot;
}

#endif
