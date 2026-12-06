#ifndef GLUON_OVERLAY_OPENGL_PRESENT_H
#define GLUON_OVERLAY_OPENGL_PRESENT_H

/// Hooks -[NSOpenGLContext flushBuffer] to route OpenGL presents through the overlay.
void gluon_overlay_install_opengl_present(void);

#endif
