#ifndef GLUON_METAL3_TRIGGER_H
#define GLUON_METAL3_TRIGGER_H

#include "metal3_trigger_state.h"

#import <objc/runtime.h>
#import <stdbool.h>

/* Hooks presentDrawable: so that the first Metal present starts the overlay's Metal hooks (see metal3_trigger.m). */
void gluon_overlay_install_metal3_trigger(void);

/* Starts the overlay's Metal hooks now if they are needed and not running yet. */
void gluon_overlay_ensure_metal3_hooks_if_needed(void);

/* Calls the overlay's hook installer init_imp on a dummy object and reports how it hooked presentDrawable: on cb_cls:
 * *out_steam_imp is Steam's new IMP, *out_mode how it relates to hook_imp. Returns true when the overlay's hook is
 * in place. */
bool gluon_metal3_run_steam_hook_init(Class cb_cls, IMP init_imp, SEL hook_sel, IMP hook_imp, IMP *out_steam_imp,
                                      GluonMetal3HookMode *out_mode);

#endif
