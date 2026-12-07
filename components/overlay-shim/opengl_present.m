#import "opengl_present.h"
#import "interpose.h"
#import "overlay_log.h"

#import <AppKit/AppKit.h>
#import <OpenGL/OpenGL.h>
#import <objc/runtime.h>
#import <stdatomic.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

typedef CGLError (*cgl_flush_fn_t)(CGLContextObj);

static _Atomic(uintptr_t) g_orig_flush_buffer = 0;
static atomic_bool g_opengl_present_seen = false;

static void hooked_flush_buffer(id self, SEL _cmd)
{
    atomic_store_explicit(&g_opengl_present_seen, true, memory_order_release);
    cgl_flush_fn_t overlay_flush = (cgl_flush_fn_t)gluon_overlay_get_cgl_flush_drawable();
    if (overlay_flush != NULL && [self isKindOfClass:[NSOpenGLContext class]]) {
        CGLContextObj ctx = [(NSOpenGLContext *)self CGLContextObj];
        if (ctx != NULL) {
            overlay_flush(ctx);
            return;
        }
    }
    IMP orig = (IMP)atomic_load_explicit(&g_orig_flush_buffer, memory_order_acquire);
    if (orig != NULL) {
        ((void (*)(id, SEL))orig)(self, _cmd);
    }
}

void gluon_overlay_install_opengl_present(void)
{
    Class cls = [NSOpenGLContext class];
    if (cls == Nil) {
        gluon_overlay_log("opengl: NSOpenGLContext missing; skipping");
        return;
    }
    SEL sel = @selector(flushBuffer);
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) {
        gluon_overlay_log("opengl: flushBuffer selector missing; skipping");
        return;
    }
    IMP orig = method_getImplementation(m);
    if (orig != (IMP)hooked_flush_buffer) {
        atomic_store_explicit(&g_orig_flush_buffer, (uintptr_t)orig, memory_order_release);
        if (!class_addMethod(cls, sel, (IMP)hooked_flush_buffer, method_getTypeEncoding(m))) {
            method_setImplementation(m, (IMP)hooked_flush_buffer);
        }
    }
    gluon_overlay_log("opengl: hooked -[NSOpenGLContext flushBuffer]");
}

bool gluon_overlay_opengl_present_seen(void)
{
    return atomic_load_explicit(&g_opengl_present_seen, memory_order_acquire);
}

#pragma clang diagnostic pop
