#ifndef GLUON_METAL3_TRIGGER_STATE_H
#define GLUON_METAL3_TRIGGER_STATE_H

#include <stdbool.h>

typedef enum {
    GLUON_METAL3_IDLE = 0,
    GLUON_METAL3_IN_PROGRESS,
    GLUON_METAL3_TRIGGERED,
    GLUON_METAL3_SKIPPED_OPENGL,
    GLUON_METAL3_SKIPPED_PRESENT,
    GLUON_METAL3_SKIPPED_UNAVAILABLE,
} GluonMetal3State;

typedef enum {
    GLUON_METAL3_ACTION_NOOP = 0,
    GLUON_METAL3_ACTION_RUN_TRIGGER,
} GluonMetal3Action;

typedef enum {
    GLUON_METAL3_CALL_ORIG = 0,
    GLUON_METAL3_CALL_EXCHANGED,
} GluonMetal3Dispatch;

/* Transitions from IDLE -> IN_PROGRESS (RUN_TRIGGER) or a terminal SKIPPED_* state (NOOP). */
GluonMetal3Action gluon_metal3_state_begin(GluonMetal3State *state, bool metal_available,
                                           bool opengl_present_seen, bool hooks_already_present,
                                           bool trigger_hook_available);

/* Completes an IN_PROGRESS transition -> TRIGGERED or SKIPPED_UNAVAILABLE. */
void gluon_metal3_state_finish(GluonMetal3State *state, bool triggered_ok);

/* Resolves whether hooked_pre_present_drawable forwards to the exchanged IMP (when entered via
 * presentDrawable: and an exchanged IMP was captured) or calls the original pre-trigger IMP
 * (when entered via steamoverlay_presentDrawable: after method_exchangeImplementations). */
GluonMetal3Dispatch gluon_metal3_resolve_dispatch(bool entered_via_present_sel, bool has_exchanged_imp);

#endif
