#ifndef GLUON_OVERLAY_INPUT_BLOCK_H
#define GLUON_OVERLAY_INPUT_BLOCK_H

/* Installs AppKit sendEvent: hooks to block game input while the Steam overlay is active. */
void gluon_overlay_install_input_block(void);

/* Dyld add-image callback handler dispatched from overlay_shim.m. */
void gluon_overlay_input_on_image(void);

/* Sets whether the Steam overlay is active (non-zero blocks game input, 0 releases it). */
void gluon_overlay_set_input_blocked(int active);

#endif
