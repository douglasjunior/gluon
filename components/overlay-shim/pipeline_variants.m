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

static os_unfair_lock g_pipe_lock = OS_UNFAIR_LOCK_INIT;
static overlay_lib_t g_libs[MAX_OVERLAY_LIBS];
static size_t g_lib_count = 0;

static overlay_pso_t g_psos[MAX_OVERLAY_PSOS];
static size_t g_pso_count = 0;
static atomic_size_t g_atomic_pso_count = 0;

static pipeline_variant_t g_variants[MAX_VARIANTS];
static size_t g_variant_count = 0;

static encoder_format_t g_encoders[ENCODER_RING_SIZE];
static size_t g_encoder_head = 0;

static IMP g_orig_new_lib = NULL;
static IMP g_orig_new_pso = NULL;
static IMP g_orig_render_encoder = NULL;
static IMP g_orig_set_pso = NULL;
static bool g_encoder_hooked = false;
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
    id<MTLLibrary> lib = ((id<MTLLibrary>(*)(id, SEL, NSString *, MTLCompileOptions *, NSError *__autoreleasing *))
        g_orig_new_lib)(self, _cmd, source, options, error);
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
    id<MTLRenderPipelineState> pso = ((id<MTLRenderPipelineState>(*)(
        id, SEL, MTLRenderPipelineDescriptor *, NSError *__autoreleasing *))g_orig_new_pso)(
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
    if (g_pso_count < MAX_OVERLAY_PSOS) {
        g_psos[g_pso_count].pso_ptr = (__bridge const void *)pso;
        g_psos[g_pso_count].orig_format = fmt;
        g_psos[g_pso_count].descriptor = copy_desc;
        g_psos[g_pso_count].orig_frag_name = descriptor.fragmentFunction.name;
        g_psos[g_pso_count].device = self;
        g_pso_count++;
        atomic_store_explicit(&g_atomic_pso_count, g_pso_count, memory_order_release);
    }
    os_unfair_lock_unlock(&g_pipe_lock);
    return pso;
}

static void record_encoder_format(const void *encoder_ptr, uint32_t fmt)
{
    os_unfair_lock_lock(&g_pipe_lock);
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

static id<MTLRenderPipelineState> get_or_create_variant(size_t pso_idx, uint32_t target_format)
{
    os_unfair_lock_lock(&g_pipe_lock);
    for (size_t i = 0; i < g_variant_count; i++) {
        if (g_variants[i].pso_idx == pso_idx && g_variants[i].target_format == target_format) {
            id<MTLRenderPipelineState> cached = g_variants[i].failed ? nil : g_variants[i].variant;
            os_unfair_lock_unlock(&g_pipe_lock);
            return cached;
        }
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
    return variant;
}

static void hooked_set_pso(id self, SEL _cmd, id<MTLRenderPipelineState> pso)
{
    if (pso == nil || atomic_load_explicit(&g_atomic_pso_count, memory_order_acquire) == 0) {
        ((void (*)(id, SEL, id))g_orig_set_pso)(self, _cmd, pso);
        return;
    }

    const void *pso_ptr = (__bridge const void *)pso;
    size_t found_idx = SIZE_MAX;
    uint32_t orig_format = 0;

    os_unfair_lock_lock(&g_pipe_lock);
    for (size_t i = 0; i < g_pso_count; i++) {
        if (g_psos[i].pso_ptr == pso_ptr) {
            found_idx = i;
            orig_format = g_psos[i].orig_format;
            break;
        }
    }
    os_unfair_lock_unlock(&g_pipe_lock);

    if (found_idx == SIZE_MAX) {
        ((void (*)(id, SEL, id))g_orig_set_pso)(self, _cmd, pso);
        return;
    }

    uint32_t target_format = 0;
    if (!lookup_encoder_format((__bridge const void *)self, &target_format)) {
        ((void (*)(id, SEL, id))g_orig_set_pso)(self, _cmd, pso);
        return;
    }

    if (gluon_overlay_select_pipeline_variant(orig_format, target_format, true) == GLUON_PIPELINE_SUBSTITUTE) {
        id<MTLRenderPipelineState> variant = get_or_create_variant(found_idx, target_format);
        if (variant != nil) {
            ((void (*)(id, SEL, id))g_orig_set_pso)(self, _cmd, variant);
            return;
        }
    }

    ((void (*)(id, SEL, id))g_orig_set_pso)(self, _cmd, pso);
}

static void ensure_encoder_hooked(id encoder)
{
    os_unfair_lock_lock(&g_pipe_lock);
    if (g_encoder_hooked || encoder == nil) {
        os_unfair_lock_unlock(&g_pipe_lock);
        return;
    }
    Method m = class_getInstanceMethod([encoder class], @selector(setRenderPipelineState:));
    if (m != NULL) {
        g_orig_set_pso = method_setImplementation(m, (IMP)hooked_set_pso);
        g_encoder_hooked = true;
    }
    os_unfair_lock_unlock(&g_pipe_lock);
}

static id<MTLRenderCommandEncoder> hooked_render_encoder(
    id self,
    SEL _cmd,
    MTLRenderPassDescriptor *desc)
{
    id<MTLRenderCommandEncoder> encoder = ((id<MTLRenderCommandEncoder>(*)(
        id, SEL, MTLRenderPassDescriptor *))g_orig_render_encoder)(self, _cmd, desc);
    if (encoder != nil && desc != nil) {
        id<MTLTexture> tex = desc.colorAttachments[0].texture;
        if (tex != nil) {
            record_encoder_format((__bridge const void *)encoder, (uint32_t)tex.pixelFormat);
        }
        ensure_encoder_hooked(encoder);
    }
    return encoder;
}

void gluon_overlay_install_pipeline_variants(void)
{
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (device == nil) {
        gluon_overlay_log("pipeline: no Metal device; skipping");
        return;
    }

    Class dev_cls = [device class];
    Method m_lib = class_getInstanceMethod(dev_cls, @selector(newLibraryWithSource:options:error:));
    Method m_pso = class_getInstanceMethod(dev_cls, @selector(newRenderPipelineStateWithDescriptor:error:));
    if (m_lib != NULL) {
        g_orig_new_lib = method_setImplementation(m_lib, (IMP)hooked_new_library_with_source);
    }
    if (m_pso != NULL) {
        g_orig_new_pso = method_setImplementation(m_pso, (IMP)hooked_new_pso);
    }

    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    if (cb != nil) {
        Method m_enc = class_getInstanceMethod([cb class], @selector(renderCommandEncoderWithDescriptor:));
        if (m_enc != NULL) {
            g_orig_render_encoder = method_setImplementation(m_enc, (IMP)hooked_render_encoder);
        }
    }

    gluon_overlay_log("pipeline: hooks installed on %s", class_getName(dev_cls));
}
