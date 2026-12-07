#include "metal3_trigger_state.h"

#include "overlay_policy.h"

GluonMetal3Action gluon_metal3_state_begin(GluonMetal3State *state, bool metal_available,
                                           bool opengl_present_seen, bool hooks_already_present,
                                           bool trigger_hook_available) {
    if (!state || *state != GLUON_METAL3_IDLE) {
        return GLUON_METAL3_ACTION_NOOP;
    }
    if (!metal_available) {
        *state = GLUON_METAL3_SKIPPED_UNAVAILABLE;
        return GLUON_METAL3_ACTION_NOOP;
    }
    if (hooks_already_present) {
        *state = GLUON_METAL3_SKIPPED_PRESENT;
        return GLUON_METAL3_ACTION_NOOP;
    }
    if (!gluon_overlay_should_trigger_metal3(opengl_present_seen, hooks_already_present)) {
        *state = GLUON_METAL3_SKIPPED_OPENGL;
        return GLUON_METAL3_ACTION_NOOP;
    }
    if (!trigger_hook_available) {
        *state = GLUON_METAL3_SKIPPED_UNAVAILABLE;
        return GLUON_METAL3_ACTION_NOOP;
    }
    *state = GLUON_METAL3_IN_PROGRESS;
    return GLUON_METAL3_ACTION_RUN_TRIGGER;
}

void gluon_metal3_state_finish(GluonMetal3State *state, bool triggered_ok) {
    if (!state || *state != GLUON_METAL3_IN_PROGRESS) return;
    *state = triggered_ok ? GLUON_METAL3_TRIGGERED : GLUON_METAL3_SKIPPED_UNAVAILABLE;
}

GluonMetal3HookMode gluon_metal3_classify_hook(bool present_imp_changed, bool overlay_sel_is_our_hook) {
    if (!present_imp_changed) return GLUON_METAL3_HOOK_NONE;
    return overlay_sel_is_our_hook ? GLUON_METAL3_HOOK_EXCHANGED : GLUON_METAL3_HOOK_REPLACED;
}

GluonMetal3Dispatch gluon_metal3_resolve_dispatch(GluonMetal3HookMode mode, bool just_triggered,
                                                  bool entered_via_present_sel) {
    if (mode == GLUON_METAL3_HOOK_EXCHANGED) {
        return entered_via_present_sel ? GLUON_METAL3_CALL_EXCHANGED : GLUON_METAL3_CALL_ORIG;
    }
    if (mode == GLUON_METAL3_HOOK_REPLACED) {
        return just_triggered ? GLUON_METAL3_CALL_EXCHANGED : GLUON_METAL3_CALL_ORIG;
    }
    return GLUON_METAL3_CALL_ORIG;
}
