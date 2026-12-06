#import "opengl_present.h"
#import "interpose.h"
#import "overlay_log.h"

#import <AppKit/AppKit.h>
#import <OpenGL/OpenGL.h>
#import <objc/runtime.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

typedef CGLError (*cgl_flush_fn_t)(CGLContextObj);

static IMP g_orig_flush_buffer = NULL;

static void hooked_flush_buffer(id self, SEL _cmd)
{
    cgl_flush_fn_t overlay_flush = (cgl_flush_fn_t)gluon_overlay_get_cgl_flush_drawable();
    if (overlay_flush != NULL && [self isKindOfClass:[NSOpenGLContext class]]) {
        CGLContextObj ctx = [(NSOpenGLContext *)self CGLContextObj];
        if (ctx != NULL) {
            overlay_flush(ctx);
            return;
        }
    }
    if (g_orig_flush_buffer != NULL) {
        ((void (*)(id, SEL))g_orig_flush_buffer)(self, _cmd);
    }
}

void gluon_overlay_install_opengl_present(void)
{
    Class cls = [NSOpenGLContext class];
    if (cls == Nil) {
        gluon_overlay_log("opengl: NSOpenGLContext missing; skipping");
        return;
    }
    Method m = class_getInstanceMethod(cls, @selector(flushBuffer));
    if (m == NULL) {
        gluon_overlay_log("opengl: flushBuffer selector missing; skipping");
        return;
    }
    g_orig_flush_buffer = method_setImplementation(m, (IMP)hooked_flush_buffer);
    gluon_overlay_log("opengl: hooked -[NSOpenGLContext flushBuffer]");
}

#pragma clang diagnostic pop
