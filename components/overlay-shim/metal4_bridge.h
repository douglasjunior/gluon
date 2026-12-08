#ifndef GLUON_OVERLAY_METAL4_BRIDGE_H
#define GLUON_OVERLAY_METAL4_BRIDGE_H

#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <stdbool.h>

/* Installs Metal 4 to Metal 3 present bridging hooks when Metal 4 is available. */
void gluon_overlay_install_metal4_bridge(id<MTLDevice> device);

/* Ensures all present selectors on drawable's class are hooked; returns false if hooking failed. */
bool gluon_metal4_ensure_drawable_hooked(id drawable);

#endif
