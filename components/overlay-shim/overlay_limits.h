#ifndef GLUON_OVERLAY_LIMITS_H
#define GLUON_OVERLAY_LIMITS_H

#include "overlay_log.h"

#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>

enum {
    GLUON_MAX_BRIDGE_DEVICES = 8,
    GLUON_BRIDGED_RING_SIZE = 16,
    GLUON_MAX_HOOKED_CLASSES = 16,
    GLUON_MAX_OVERLAY_LIBS = 8,
    GLUON_MAX_OVERLAY_PSOS = 32,
    GLUON_MAX_VARIANTS = 64,
    GLUON_ENCODER_RING_SIZE = 64,
    GLUON_MAX_INTERPOSE_ENTRIES = 64,
};

#define GLUON_BRIDGED_EVICT_NS 500000000ULL

/* Logs, once per table, that a fixed-size table is full and what happens to what does not fit. */
static inline void gluon_overlay_log_overflow_once(atomic_bool *logged, const char *what, size_t cap,
                                                   const char *consequence) {
    if (!atomic_exchange_explicit(logged, true, memory_order_acq_rel)) {
        gluon_overlay_log("%s is full (%zu entries): %s", what, cap, consequence);
    }
}

#endif
