#ifndef GLUON_METAL3_TRIGGER_H
#define GLUON_METAL3_TRIGGER_H

#include "metal3_trigger_state.h"

#import <objc/runtime.h>
#import <stdbool.h>

/// Installs the presentDrawable: pre-trigger if Metal 3 overlay hooks are not yet active.
void gluon_overlay_install_metal3_trigger(void);

/// Ensures gameoverlayrenderer's Metal 3 hooks are active when Metal presentation is used.
void gluon_overlay_ensure_metal3_hooks_if_needed(void);

/// Invokes the late Metal 3 trigger IMP and classifies how Steam hooked presentDrawable:.
bool gluon_metal3_run_trigger(Class cb_cls, IMP init_imp, SEL hook_sel, IMP hook_imp,
                              IMP *out_steam_imp, GluonMetal3HookMode *out_mode);

#endif
