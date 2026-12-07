#ifndef GLUON_PTR_RING_H
#define GLUON_PTR_RING_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    const void *key;
    uint64_t value;
    uint64_t timestamp_ns;
} GluonPtrRingEntry;

typedef struct {
    GluonPtrRingEntry *entries;
    size_t capacity;
    size_t head;
    size_t count;
} GluonPtrRing;

static inline void gluon_ptr_ring_init(GluonPtrRing *ring, GluonPtrRingEntry *storage, size_t capacity) {
    ring->entries = storage;
    ring->capacity = capacity;
    ring->head = 0;
    ring->count = 0;
    for (size_t i = 0; i < capacity; i++) {
        storage[i].key = NULL;
        storage[i].value = 0;
        storage[i].timestamp_ns = 0;
    }
}

/* Inserts or updates key. Returns true if an active entry had to be evicted (ring full). */
static inline bool gluon_ptr_ring_upsert(GluonPtrRing *ring, const void *key, uint64_t value, uint64_t now_ns) {
    if (!ring || !ring->entries || ring->capacity == 0 || !key) return false;
    for (size_t i = 0; i < ring->capacity; i++) {
        if (ring->entries[i].key == key) {
            ring->entries[i].value = value;
            ring->entries[i].timestamp_ns = now_ns;
            return false;
        }
    }
    size_t start = ring->head % ring->capacity;
    size_t slot = start;
    bool found_free = false;
    for (size_t i = 0; i < ring->capacity; i++) {
        size_t idx = (start + i) % ring->capacity;
        if (ring->entries[idx].key == NULL) {
            slot = idx;
            found_free = true;
            break;
        }
    }
    bool evicted = !found_free;
    if (!evicted) ring->count++;
    ring->entries[slot].key = key;
    ring->entries[slot].value = value;
    ring->entries[slot].timestamp_ns = now_ns;
    ring->head = (slot + 1) % ring->capacity;
    return evicted;
}

static inline bool gluon_ptr_ring_lookup(const GluonPtrRing *ring, const void *key, uint64_t *out_value) {
    if (!ring || !ring->entries || !key) return false;
    for (size_t i = 0; i < ring->capacity; i++) {
        if (ring->entries[i].key == key) {
            if (out_value) *out_value = ring->entries[i].value;
            return true;
        }
    }
    return false;
}

/* Looks up key (evicting entries older than ttl_ns if ttl_ns > 0) and removes it if found. */
static inline bool gluon_ptr_ring_consume(GluonPtrRing *ring, const void *key, uint64_t now_ns, uint64_t ttl_ns,
                                          uint64_t *out_value) {
    if (!ring || !ring->entries || !key) return false;
    bool found = false;
    for (size_t i = 0; i < ring->capacity; i++) {
        const void *k = ring->entries[i].key;
        if (!k) continue;
        if (ttl_ns > 0 && (now_ns - ring->entries[i].timestamp_ns) > ttl_ns) {
            ring->entries[i].key = NULL;
            if (ring->count > 0) ring->count--;
            continue;
        }
        if (k == key) {
            if (out_value) *out_value = ring->entries[i].value;
            ring->entries[i].key = NULL;
            if (ring->count > 0) ring->count--;
            found = true;
            break;
        }
    }
    return found;
}

#endif
