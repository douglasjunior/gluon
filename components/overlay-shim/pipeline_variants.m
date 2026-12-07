#import "pipeline_variants.h"
#import "overlay_log.h"
#import "overlay_policy.h"

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdint.h>

#define MAX_OVERLAY_LIBS 8
#define MAX_OVERLAY_PSOS 32
#define MAX_VARIANTS 64
#define ENCODER_RING_SIZE 64
#define MAX_HOOKED_ENCODER_CLASSES 16

typedef struct {
    const void *device_ptr;
    id<MTLLibrary> library;
} overlay_lib_t;

typedef struct {
    const void *pso_ptr;
    uint32_t orig_format;
    MTLRenderPipelineDescriptor *descriptor;
    NSString *orig_frag_name;
    id<MTLDevice> device;
} overlay_pso_t;

typedef struct {
    size_t pso_idx;
    uint32_t target_format;
    id<MTLRenderPipelineState> variant;
    bool failed;
} pipeline_variant_t;

typedef struct {
    const void *encoder_ptr;
    uint32_t pixel_format;
} encoder_format_t;

typedef struct {
    Class cls;
    IMP orig_set_pso;
} encoder_hook_t;

static os_unfair_lock g_pipe_lock = OS_UNFAIR_LOCK_INIT;
static os_unfair_lock g_compile_lock = OS_UNFAIR_LOCK_INIT;

static overlay_lib_t g_libs[MAX_OVERLAY_LIBS];
static size_t g_lib_count = 0;

static overlay_pso_t g_psos[MAX_OVERLAY_PSOS];
static atomic_size_t g_pso_count = 0;

static pipeline_variant_t g_variants[MAX_VARIANTS];
static size_t g_variant_count = 0;
static atomic_bool g_logged_variant_full = false;

static encoder_format_t g_encoders[ENCODER_RING_SIZE];
static size_t g_encoder_head = 0;

static encoder_hook_t g_encoder_hooks[MAX_HOOKED_ENCODER_CLASSES];
static atomic_size_t g_encoder_hook_count = 0;

static _Atomic(uintptr_t) g_orig_new_lib = 0;
static _Atomic(uintptr_t) g_orig_new_pso = 0;
static _Atomic(uintptr_t) g_orig_render_encoder = 0;
static __thread bool g_compiling_variant = false;

static id<MTLLibrary> find_overlay_library(id<MTLDevice> device)
{
    const void *dev_ptr = (__bridge const void *)device;
    for (size_t i = 0; i < g_lib_count; i++) {
        if (g_libs[i].device_ptr == dev_ptr) {
            return g_libs[i].library;
        }
    }
    return nil;
}

static id<MTLLibrary> hooked_new_library_with_source(
    id self,
    SEL _cmd,
    NSString *source,
    MTLCompileOptions *options,
    NSError *__autoreleasing *error)
{
    IMP orig = (IMP)atomic_load_explicit(&g_orig_new_lib, memory_order_acquire);
    if (orig == NULL) {
        return nil;
    }
    id<MTLLibrary> lib = ((id<MTLLibrary>(*)(id, SEL, NSString *, MTLCompileOptions *, NSError *__autoreleasing *))
        orig)(self, _cmd, source, options, error);
    if (lib != nil && source != nil && [source containsString:@"steamoverlay_"]) {
        const void *dev_ptr = (__bridge const void *)self;
        os_unfair_lock_lock(&g_pipe_lock);
        bool updated = false;
        for (size_t i = 0; i < g_lib_count; i++) {
            if (g_libs[i].device_ptr == dev_ptr) {
                g_libs[i].library = lib;
                updated = true;
                break;
            }
        }
        if (!updated && g_lib_count < MAX_OVERLAY_LIBS) {
            g_libs[g_lib_count].device_ptr = dev_ptr;
            g_libs[g_lib_count].library = lib;
            g_lib_count++;
        }
        os_unfair_lock_unlock(&g_pipe_lock);
    }
    return lib;
}

static id<MTLRenderPipelineState> hooked_new_pso(
    id self,
    SEL _cmd,
    MTLRenderPipelineDescriptor *descriptor,
    NSError *__autoreleasing *error)
{
    IMP orig = (IMP)atomic_load_explicit(&g_orig_new_pso, memory_order_acquire);
    if (orig == NULL) {
        return nil;
    }
    id<MTLRenderPipelineState> pso = ((id<MTLRenderPipelineState>(*)(
        id, SEL, MTLRenderPipelineDescriptor *, NSError *__autoreleasing *))orig)(
        self, _cmd, descriptor, error);

    if (g_compiling_variant || pso == nil || descriptor == nil) {
        return pso;
    }

    const char *vert_name = descriptor.vertexFunction.name.UTF8String;
    const char *frag_name = descriptor.fragmentFunction.name.UTF8String;
    if (!gluon_overlay_is_overlay_shader(vert_name) && !gluon_overlay_is_overlay_shader(frag_name)) {
        return pso;
    }

    MTLRenderPipelineDescriptor *copy_desc = [descriptor copy];
    uint32_t fmt = (uint32_t)descriptor.colorAttachments[0].pixelFormat;

    os_unfair_lock_lock(&g_pipe_lock);
    size_t count = atomic_load_explicit(&g_pso_count, memory_order_relaxed);
    if (count < MAX_OVERLAY_PSOS) {
        g_psos[count].pso_ptr = (__bridge const void *)pso;
        g_psos[count].orig_format = fmt;
        g_psos[count].descriptor = copy_desc;
        g_psos[count].orig_frag_name = descriptor.fragmentFunction.name;
        g_psos[count].device = self;
        atomic_store_explicit(&g_pso_count, count + 1, memory_order_release);
    }
    os_unfair_lock_unlock(&g_pipe_lock);
    return pso;
}

static void record_encoder_format(const void *encoder_ptr, uint32_t fmt)
{
    os_unfair_lock_lock(&g_pipe_lock);
    for (size_t i = 0; i < ENCODER_RING_SIZE; i++) {
        if (g_encoders[i].encoder_ptr == encoder_ptr) {
            g_encoders[i].pixel_format = fmt;
            os_unfair_lock_unlock(&g_pipe_lock);
            return;
        }
    }
    size_t slot = g_encoder_head % ENCODER_RING_SIZE;
    g_encoders[slot].encoder_ptr = encoder_ptr;
    g_encoders[slot].pixel_format = fmt;
    g_encoder_head++;
    os_unfair_lock_unlock(&g_pipe_lock);
}

static bool lookup_encoder_format(const void *encoder_ptr, uint32_t *out_fmt)
{
    os_unfair_lock_lock(&g_pipe_lock);
    for (size_t i = 0; i < ENCODER_RING_SIZE; i++) {
        if (g_encoders[i].encoder_ptr == encoder_ptr) {
            *out_fmt = g_encoders[i].pixel_format;
            os_unfair_lock_unlock(&g_pipe_lock);
            return true;
        }
    }
    os_unfair_lock_unlock(&g_pipe_lock);
    return false;
}

static id<MTLRenderPipelineState> lookup_cached_variant_locked(
    size_t pso_idx,
    uint32_t target_format,
    bool *out_found)
{
    for (size_t i = 0; i < g_variant_count; i++) {
        if (g_variants[i].pso_idx == pso_idx && g_variants[i].target_format == target_format) {
            *out_found = true;
            return g_variants[i].failed ? nil : g_variants[i].variant;
        }
    }
    *out_found = false;
    return nil;
}

static id<MTLRenderPipelineState> get_or_create_variant(size_t pso_idx, uint32_t target_format)
{
    bool found = false;
    os_unfair_lock_lock(&g_pipe_lock);
    id<MTLRenderPipelineState> cached = lookup_cached_variant_locked(pso_idx, target_format, &found);
    bool full = (!found && g_variant_count >= MAX_VARIANTS);
    os_unfair_lock_unlock(&g_pipe_lock);

    if (found) {
        return cached;
    }
    if (full) {
        if (!atomic_exchange(&g_logged_variant_full, true)) {
            gluon_overlay_log("pipeline: variant cache full (%d); using original pipeline", MAX_VARIANTS);
        }
        return nil;
    }

    os_unfair_lock_lock(&g_compile_lock);

    os_unfair_lock_lock(&g_pipe_lock);
    cached = lookup_cached_variant_locked(pso_idx, target_format, &found);
    if (found) {
        os_unfair_lock_unlock(&g_pipe_lock);
        os_unfair_lock_unlock(&g_compile_lock);
        return cached;
    }
    if (g_variant_count >= MAX_VARIANTS) {
        os_unfair_lock_unlock(&g_pipe_lock);
        os_unfair_lock_unlock(&g_compile_lock);
        if (!atomic_exchange(&g_logged_variant_full, true)) {
            gluon_overlay_log("pipeline: variant cache full (%d); using original pipeline", MAX_VARIANTS);
        }
        return nil;
    }
    overlay_pso_t entry = g_psos[pso_idx];
    id<MTLLibrary> lib = find_overlay_library(entry.device);
    os_unfair_lock_unlock(&g_pipe_lock);

    MTLRenderPipelineDescriptor *desc = [entry.descriptor copy];
    desc.colorAttachments[0].pixelFormat = (MTLPixelFormat)target_format;

    const char *new_frag = gluon_overlay_shader_for_format(target_format, entry.orig_frag_name.UTF8String);
    if (new_frag != NULL && lib != nil) {
        id<MTLFunction> fn = [lib newFunctionWithName:@(new_frag)];
        if (fn != nil) {
            desc.fragmentFunction = fn;
        }
    }

    NSError *err = nil;
    g_compiling_variant = true;
    id<MTLRenderPipelineState> variant = [entry.device newRenderPipelineStateWithDescriptor:desc error:&err];
    g_compiling_variant = false;

    if (variant == nil) {
        gluon_overlay_log("pipeline: failed to build variant for format %u (%s)",
                          target_format, err ? err.localizedDescription.UTF8String : "unknown");
    } else {
        gluon_overlay_log("pipeline: created variant for format %u (from %u)",
                          target_format, entry.orig_format);
    }

    os_unfair_lock_lock(&g_pipe_lock);
    if (g_variant_count < MAX_VARIANTS) {
        g_variants[g_variant_count].pso_idx = pso_idx;
        g_variants[g_variant_count].target_format = target_format;
        g_variants[g_variant_count].variant = variant;
        g_variants[g_variant_count].failed = (variant == nil);
        g_variant_count++;
    }
    os_unfair_lock_unlock(&g_pipe_lock);

    os_unfair_lock_unlock(&g_compile_lock);
    return variant;
}

static IMP lookup_encoder_orig(Class cls)
{
    size_t count = atomic_load_explicit(&g_encoder_hook_count, memory_order_acquire);
    if (count == 1 && g_encoder_hooks[0].cls == cls) {
        return g_encoder_hooks[0].orig_set_pso;
    }

    os_unfair_lock_lock(&g_pipe_lock);
    count = atomic_load_explicit(&g_encoder_hook_count, memory_order_relaxed);
    for (Class c = cls; c != Nil; c = class_getSuperclass(c)) {
        for (size_t i = 0; i < count; i++) {
            if (g_encoder_hooks[i].cls == c) {
                IMP imp = g_encoder_hooks[i].orig_set_pso;
                os_unfair_lock_unlock(&g_pipe_lock);
                return imp;
            }
        }
    }
    os_unfair_lock_unlock(&g_pipe_lock);
    return NULL;
}

static void hooked_set_pso(id self, SEL _cmd, id<MTLRenderPipelineState> pso)
{
    IMP orig = lookup_encoder_orig(object_getClass(self));
    if (orig == NULL) {
        return;
    }
    size_t pso_count = atomic_load_explicit(&g_pso_count, memory_order_acquire);
    if (pso == nil || pso_count == 0) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, pso);
        return;
    }

    const void *pso_ptr = (__bridge const void *)pso;
    size_t found_idx = SIZE_MAX;
    uint32_t orig_format = 0;

    os_unfair_lock_lock(&g_pipe_lock);
    pso_count = atomic_load_explicit(&g_pso_count, memory_order_relaxed);
    for (size_t i = 0; i < pso_count; i++) {
        if (g_psos[i].pso_ptr == pso_ptr) {
            found_idx = i;
            orig_format = g_psos[i].orig_format;
            break;
        }
    }
    os_unfair_lock_unlock(&g_pipe_lock);

    if (found_idx == SIZE_MAX) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, pso);
        return;
    }

    uint32_t target_format = 0;
    if (!lookup_encoder_format((__bridge const void *)self, &target_format)) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, pso);
        return;
    }

    if (gluon_overlay_select_pipeline_variant(orig_format, target_format, true) == GLUON_PIPELINE_SUBSTITUTE) {
        id<MTLRenderPipelineState> variant = get_or_create_variant(found_idx, target_format);
        if (variant != nil) {
            ((void (*)(id, SEL, id))orig)(self, _cmd, variant);
            return;
        }
    }

    ((void (*)(id, SEL, id))orig)(self, _cmd, pso);
}

static void ensure_encoder_hooked(id encoder)
{
    if (encoder == nil) {
        return;
    }
    Class cls = object_getClass(encoder);
    if (cls == Nil) {
        return;
    }

    size_t count = atomic_load_explicit(&g_encoder_hook_count, memory_order_acquire);
    if (count == 1 && g_encoder_hooks[0].cls == cls) {
        return;
    }

    os_unfair_lock_lock(&g_pipe_lock);
    count = atomic_load_explicit(&g_encoder_hook_count, memory_order_relaxed);
    for (size_t i = 0; i < count; i++) {
        if (g_encoder_hooks[i].cls == cls) {
            os_unfair_lock_unlock(&g_pipe_lock);
            return;
        }
    }
    if (count >= MAX_HOOKED_ENCODER_CLASSES) {
        os_unfair_lock_unlock(&g_pipe_lock);
        return;
    }

    SEL sel = @selector(setRenderPipelineState:);
    Method m = class_getInstanceMethod(cls, sel);
    if (m != NULL) {
        IMP orig = method_getImplementation(m);
        if (orig != (IMP)hooked_set_pso) {
            g_encoder_hooks[count].cls = cls;
            g_encoder_hooks[count].orig_set_pso = orig;
            atomic_store_explicit(&g_encoder_hook_count, count + 1, memory_order_release);
            if (!class_addMethod(cls, sel, (IMP)hooked_set_pso, method_getTypeEncoding(m))) {
                method_setImplementation(m, (IMP)hooked_set_pso);
            }
        }
    }
    os_unfair_lock_unlock(&g_pipe_lock);
}

static id<MTLRenderCommandEncoder> hooked_render_encoder(
    id self,
    SEL _cmd,
    MTLRenderPassDescriptor *desc)
{
    IMP orig = (IMP)atomic_load_explicit(&g_orig_render_encoder, memory_order_acquire);
    if (orig == NULL) {
        return nil;
    }
    id<MTLRenderCommandEncoder> encoder = ((id<MTLRenderCommandEncoder>(*)(
        id, SEL, MTLRenderPassDescriptor *))orig)(self, _cmd, desc);
    if (encoder != nil && desc != nil) {
        id<MTLTexture> tex = desc.colorAttachments[0].texture;
        if (tex != nil) {
            record_encoder_format((__bridge const void *)encoder, (uint32_t)tex.pixelFormat);
        }
        ensure_encoder_hooked(encoder);
    }
    return encoder;
}

static void install_atomic_hook(Class cls, SEL sel, IMP hook_imp, _Atomic(uintptr_t) *out_orig)
{
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) {
        return;
    }
    IMP orig = method_getImplementation(m);
    if (orig == hook_imp) {
        return;
    }
    atomic_store_explicit(out_orig, (uintptr_t)orig, memory_order_release);
    if (!class_addMethod(cls, sel, hook_imp, method_getTypeEncoding(m))) {
        method_setImplementation(m, hook_imp);
    }
}

void gluon_overlay_install_pipeline_variants(void)
{
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (device == nil) {
        gluon_overlay_log("pipeline: no Metal device; skipping");
        return;
    }

    Class dev_cls = [device class];
    install_atomic_hook(
        dev_cls,
        @selector(newLibraryWithSource:options:error:),
        (IMP)hooked_new_library_with_source,
        &g_orig_new_lib);
    install_atomic_hook(
        dev_cls,
        @selector(newRenderPipelineStateWithDescriptor:error:),
        (IMP)hooked_new_pso,
        &g_orig_new_pso);

    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    if (cb != nil) {
        install_atomic_hook(
            [cb class],
            @selector(renderCommandEncoderWithDescriptor:),
            (IMP)hooked_render_encoder,
            &g_orig_render_encoder);
    }

    gluon_overlay_log("pipeline: hooks installed on %s", class_getName(dev_cls));
}
