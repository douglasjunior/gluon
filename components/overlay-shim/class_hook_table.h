#ifndef GLUON_CLASS_HOOK_TABLE_H
#define GLUON_CLASS_HOOK_TABLE_H

#include <stdbool.h>
#include <stddef.h>

#define GLUON_MAX_CLASS_HOOK_SLOTS 4

typedef struct {
    const void *cls;
    void *orig_imps[GLUON_MAX_CLASS_HOOK_SLOTS];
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
    for (size_t i = 0; i < GLUON_MAX_CLASS_HOOK_SLOTS; i++) slot->orig_imps[i] = NULL;
    t->count++;
    return slot;
}

static inline void gluon_class_hook_remove_last(GluonClassHookTable *t, const void *cls) {
    if (!t || !t->entries || t->count == 0) return;
    if (t->entries[t->count - 1].cls == cls) {
        t->count--;
        t->entries[t->count].cls = NULL;
        for (size_t i = 0; i < GLUON_MAX_CLASS_HOOK_SLOTS; i++) {
            t->entries[t->count].orig_imps[i] = NULL;
        }
    }
}

#endif
