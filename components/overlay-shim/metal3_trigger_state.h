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

/* How the overlay hooked presentDrawable: around Gluon's hook (see metal3_trigger.m). */
typedef enum {
    GLUON_METAL3_HOOK_NONE = 0,
    GLUON_METAL3_HOOK_EXCHANGED,
    GLUON_METAL3_HOOK_REPLACED,
} GluonMetal3HookMode;

typedef enum {
    GLUON_METAL3_CALL_ORIGINAL = 0,
    GLUON_METAL3_FORWARD_TO_STEAM,
} GluonMetal3Dispatch;

/* Transitions from IDLE -> IN_PROGRESS (RUN_TRIGGER) or a terminal SKIPPED_* state (NOOP). */
GluonMetal3Action gluon_metal3_state_begin(GluonMetal3State *state, bool metal_available, bool opengl_present_seen,
                                           bool hooks_already_present, bool trigger_hook_available);

/* Completes an IN_PROGRESS transition -> TRIGGERED or SKIPPED_UNAVAILABLE. */
void gluon_metal3_state_finish(GluonMetal3State *state, bool triggered_ok);

/* EXCHANGED when steamoverlay_presentDrawable: now holds Gluon's hook, REPLACED when only presentDrawable: changed. */
GluonMetal3HookMode gluon_metal3_classify_hook(bool present_imp_changed, bool overlay_sel_is_our_hook);

/* Resolves whether hooked_present_drawable forwards to Steam's IMP or calls the original
 * pre-trigger IMP, handling both method_exchangeImplementations and replace-and-chain. */
GluonMetal3Dispatch gluon_metal3_resolve_dispatch(GluonMetal3HookMode mode, bool just_triggered,
                                                  bool entered_via_present_sel);

#endif
