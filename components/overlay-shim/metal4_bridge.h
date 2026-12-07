#ifndef GLUON_OVERLAY_METAL4_BRIDGE_H
#define GLUON_OVERLAY_METAL4_BRIDGE_H

/// Installs Metal 4 to Metal 3 present bridging hooks when Metal 4 is available.
void gluon_overlay_install_metal4_bridge(void);

/// Ensures gameoverlayrenderer's Metal 3 hooks are active when Metal presentation is used.
void gluon_overlay_ensure_metal3_hooks_if_needed(void);

#endif
