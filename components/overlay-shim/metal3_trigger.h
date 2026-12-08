#ifndef GLUON_METAL3_TRIGGER_H
#define GLUON_METAL3_TRIGGER_H

#import <objc/runtime.h>
#import <stdbool.h>

/* Hooks -[cb_cls presentDrawable:] so that the first Metal present starts the overlay's Metal hooks, whose installer
 * the overlay put on app_cls (see metal3_trigger.m). The shim passes the concrete Metal command buffer class and
 * NSApplication. */
void gluon_metal3_install_trigger(Class cb_cls, Class app_cls);

/* Starts the overlay's Metal hooks now if a title needs them and they have not been started or skipped yet. Returns
 * true only for the call that started them. */
bool gluon_metal3_start_steam_hooks_once(void);

/* Why the overlay's Metal hooks must not be started, or NULL when they should be. */
const char *gluon_metal3_skip_reason(bool metal_available, bool steam_hooks_present, bool opengl_present_seen,
                                     bool steam_installer_present);

#endif
