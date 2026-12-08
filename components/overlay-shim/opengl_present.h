#ifndef GLUON_OVERLAY_OPENGL_PRESENT_H
#define GLUON_OVERLAY_OPENGL_PRESENT_H

#include <stdbool.h>

/* Hooks -[NSOpenGLContext flushBuffer] to route OpenGL presents through the overlay. */
void gluon_overlay_install_opengl_present(void);

/* Returns true once -[NSOpenGLContext flushBuffer] has been invoked by the process. */
bool gluon_overlay_opengl_present_seen(void);

#endif
