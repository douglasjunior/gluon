#import "pipeline_variants.h"
#import "objc_hook.h"
#import "overlay_limits.h"
#import "overlay_log.h"
#import "overlay_policy.h"
#import "ptr_ring.h"

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdint.h>

enum {
    ENCODER_SLOT_SET_PSO = 0,
    ENCODER_SLOT_END_ENCODING = 1,
};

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

static os_unfair_lock g_pipe_lock = OS_UNFAIR_LOCK_INIT;
static os_unfair_lock g_compile_lock = OS_UNFAIR_LOCK_INIT;

static overlay_lib_t g_libs[GLUON_MAX_OVERLAY_LIBS];
static size_t g_lib_count = 0;
static atomic_bool g_logged_lib_full = false;

static overlay_pso_t g_psos[GLUON_MAX_OVERLAY_PSOS];
static atomic_size_t g_pso_count = 0;
static atomic_bool g_logged_pso_full = false;

static pipeline_variant_t g_variants[GLUON_MAX_VARIANTS];
static size_t g_variant_count = 0;
static atomic_bool g_logged_variant_full = false;

static GluonPtrRingEntry g_encoder_storage[GLUON_ENCODER_RING_SIZE];
static GluonPtrRing g_encoder_ring;
static atomic_bool g_logged_encoder_evict = false;

static GluonClassHookEntry g_encoder_hook_storage[GLUON_MAX_HOOKED_CLASSES];
static GluonClassHookTable g_encoder_hook_table;
static atomic_size_t g_encoder_hook_count = 0;
static atomic_bool g_logged_encoder_hook_full = false;

static _Atomic(uintptr_t) g_orig_new_lib = 0;
static _Atomic(uintptr_t) g_orig_new_pso = 0;
static _Atomic(uintptr_t) g_orig_render_encoder = 0;
/* Explicit pipeline tracking state: INACTIVE until the first overlay PSO is created.
 * While INACTIVE, hooked_render_encoder performs zero per-encoder work. Measured in
 * gameoverlayrenderer.dylib (arm64; see docs/STEAM-INTEGRATION-SPEC.md): presentDrawable:
 * initializes CMetalDeviceCache (compiling steamoverlay_* and creating all 4 overlay PSOs)
 * before opening any overlay render command encoder, so no overlay encoder is open prior to
 * activation. Any already-open encoder belongs to the game and never binds an overlay PSO. */
static _Atomic(int) g_tracking_state = GLUON_PIPELINE_TRACKING_INACTIVE;
static __thread bool g_compiling_variant = false;

static id<MTLLibrary> find_overlay_library(id<MTLDevice> device)
{
    const void *dev_ptr = (__bridge const void *)device;
    for (size_t i = 0; i < g_lib_count; i++) {
        if (g_libs[i].device_ptr == dev_ptr) return g_libs[i].library;
    }
    return nil;
}

static id<MTLLibrary> hooked_new_library_with_source(
    id self, SEL _cmd, NSString *source, MTLCompileOptions *options, NSError *__autoreleasing *error)
{
    IMP orig = (IMP)atomic_load_explicit(&g_orig_new_lib, memory_order_acquire);
    if (orig == NULL) return nil;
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
        if (!updated) {
            if (g_lib_count < GLUON_MAX_OVERLAY_LIBS) {
                g_libs[g_lib_count].device_ptr = dev_ptr;
                g_libs[g_lib_count].library = lib;
                g_lib_count++;
            } else {
                gluon_overlay_log_overflow_once(&g_logged_lib_full, "pipeline: overlay library table",
                                                GLUON_MAX_OVERLAY_LIBS);
            }
        }
        os_unfair_lock_unlock(&g_pipe_lock);
    }
    return lib;
}

static id<MTLRenderPipelineState> hooked_new_pso(
    id self, SEL _cmd, MTLRenderPipelineDescriptor *descriptor, NSError *__autoreleasing *error)
{
    IMP orig = (IMP)atomic_load_explicit(&g_orig_new_pso, memory_order_acquire);
    if (orig == NULL) return nil;
    id<MTLRenderPipelineState> pso = ((id<MTLRenderPipelineState>(*)(
        id, SEL, MTLRenderPipelineDescriptor *, NSError *__autoreleasing *))orig)(self, _cmd, descriptor, error);

    if (g_compiling_variant || pso == nil || descriptor == nil) return pso;

    const char *vert_name = descriptor.vertexFunction.name.UTF8String;
    const char *frag_name = descriptor.fragmentFunction.name.UTF8String;
    if (!gluon_overlay_is_overlay_shader(vert_name) && !gluon_overlay_is_overlay_shader(frag_name)) {
        return pso;
    }

    MTLRenderPipelineDescriptor *copy_desc = [descriptor copy];
    uint32_t fmt = (uint32_t)descriptor.colorAttachments[0].pixelFormat;

    os_unfair_lock_lock(&g_pipe_lock);
    size_t count = atomic_load_explicit(&g_pso_count, memory_order_relaxed);
    if (count < GLUON_MAX_OVERLAY_PSOS) {
        g_psos[count].pso_ptr = (__bridge const void *)pso;
        g_psos[count].orig_format = fmt;
        g_psos[count].descriptor = copy_desc;
        g_psos[count].orig_frag_name = descriptor.fragmentFunction.name;
        g_psos[count].device = self;
        atomic_store_explicit(&g_pso_count, count + 1, memory_order_release);
    } else {
        gluon_overlay_log_overflow_once(&g_logged_pso_full, "pipeline: overlay PSO table", GLUON_MAX_OVERLAY_PSOS);
    }
    os_unfair_lock_unlock(&g_pipe_lock);
    (void)gluon_pipeline_tracking_activate(&g_tracking_state);
    return pso;
}

static void record_encoder_format(const void *encoder_ptr, uint32_t fmt)
{
    os_unfair_lock_lock(&g_pipe_lock);
    if (g_encoder_ring.entries == NULL) {
        gluon_ptr_ring_init(&g_encoder_ring, g_encoder_storage, GLUON_ENCODER_RING_SIZE);
    }
    bool evicted = gluon_ptr_ring_upsert(&g_encoder_ring, encoder_ptr, fmt, 0);
    os_unfair_lock_unlock(&g_pipe_lock);
    if (evicted) {
        gluon_overlay_log_overflow_once(&g_logged_encoder_evict, "pipeline: encoder ring", GLUON_ENCODER_RING_SIZE);
    }
}

static bool lookup_encoder_format(const void *encoder_ptr, uint32_t *out_fmt)
{
    uint64_t val = 0;
    os_unfair_lock_lock(&g_pipe_lock);
    bool found = gluon_ptr_ring_lookup(&g_encoder_ring, encoder_ptr, &val);
    os_unfair_lock_unlock(&g_pipe_lock);
    if (found) *out_fmt = (uint32_t)val;
    return found;
}

static id<MTLRenderPipelineState> lookup_cached_variant_locked(
    size_t pso_idx, uint32_t target_format, bool *out_found)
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

static id<MTLRenderPipelineState> compile_pipeline_variant(overlay_pso_t entry, id<MTLLibrary> lib,
                                                         uint32_t target_format)
{
    MTLRenderPipelineDescriptor *desc = [entry.descriptor copy];
    desc.colorAttachments[0].pixelFormat = (MTLPixelFormat)target_format;

    const char *new_frag = gluon_overlay_shader_for_format(target_format, entry.orig_frag_name.UTF8String);
    if (new_frag != NULL && lib != nil) {
        id<MTLFunction> fn = [lib newFunctionWithName:@(new_frag)];
        if (fn != nil) desc.fragmentFunction = fn;
    }

    NSError *err = nil;
    g_compiling_variant = true;
    id<MTLRenderPipelineState> variant = [entry.device newRenderPipelineStateWithDescriptor:desc error:&err];
    g_compiling_variant = false;

    if (variant == nil) {
        gluon_overlay_log("pipeline: failed to build variant for format %u (%s)",
                          target_format, err ? err.localizedDescription.UTF8String : "unknown");
    } else {
        gluon_overlay_log("pipeline: created variant for format %u (from %u)", target_format, entry.orig_format);
    }
    return variant;
}

static id<MTLRenderPipelineState> get_or_create_variant(size_t pso_idx, uint32_t target_format)
{
    bool found = false;
    os_unfair_lock_lock(&g_pipe_lock);
    id<MTLRenderPipelineState> cached = lookup_cached_variant_locked(pso_idx, target_format, &found);
    bool full = (!found && g_variant_count >= GLUON_MAX_VARIANTS);
    os_unfair_lock_unlock(&g_pipe_lock);

    if (found) return cached;
    if (full) {
        gluon_overlay_log_overflow_once(&g_logged_variant_full, "pipeline: variant cache", GLUON_MAX_VARIANTS);
        return nil;
    }

    os_unfair_lock_lock(&g_compile_lock);
    os_unfair_lock_lock(&g_pipe_lock);
    cached = lookup_cached_variant_locked(pso_idx, target_format, &found);
    if (found || g_variant_count >= GLUON_MAX_VARIANTS) {
        bool overflow = !found;
        os_unfair_lock_unlock(&g_pipe_lock);
        os_unfair_lock_unlock(&g_compile_lock);
        if (overflow) {
            gluon_overlay_log_overflow_once(&g_logged_variant_full, "pipeline: variant cache", GLUON_MAX_VARIANTS);
        }
        return found ? cached : nil;
    }
    overlay_pso_t entry = g_psos[pso_idx];
    id<MTLLibrary> lib = find_overlay_library(entry.device);
    os_unfair_lock_unlock(&g_pipe_lock);

    id<MTLRenderPipelineState> variant = compile_pipeline_variant(entry, lib, target_format);

    os_unfair_lock_lock(&g_pipe_lock);
    if (g_variant_count < GLUON_MAX_VARIANTS) {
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

static void hooked_set_pso(id self, SEL _cmd, id<MTLRenderPipelineState> pso, IMP orig)
{
    if (pso == nil) {
        ((void (*)(id, SEL, id))orig)(self, _cmd, pso);
        return;
    }

    const void *pso_ptr = (__bridge const void *)pso;
    size_t found_idx = SIZE_MAX;
    uint32_t orig_format = 0;

    os_unfair_lock_lock(&g_pipe_lock);
    size_t pso_count = atomic_load_explicit(&g_pso_count, memory_order_relaxed);
    for (size_t i = 0; i < pso_count; i++) {
        if (g_psos[i].pso_ptr == pso_ptr) {
            found_idx = i;
            orig_format = g_psos[i].orig_format;
            break;
        }
    }
    os_unfair_lock_unlock(&g_pipe_lock);

    uint32_t target_format = 0;
    if (found_idx != SIZE_MAX && lookup_encoder_format((__bridge const void *)self, &target_format) &&
        gluon_overlay_select_pipeline_variant(orig_format, target_format, true) == GLUON_PIPELINE_SUBSTITUTE) {
        id<MTLRenderPipelineState> variant = get_or_create_variant(found_idx, target_format);
        if (variant != nil) {
            ((void (*)(id, SEL, id))orig)(self, _cmd, variant);
            return;
        }
    }

    ((void (*)(id, SEL, id))orig)(self, _cmd, pso);
}

static void hooked_end_encoding(id self, SEL _cmd, IMP orig)
{
    os_unfair_lock_lock(&g_pipe_lock);
    gluon_ptr_ring_consume(&g_encoder_ring, (__bridge const void *)self, 0, 0, NULL);
    os_unfair_lock_unlock(&g_pipe_lock);
    ((void (*)(id, SEL))orig)(self, _cmd);
}

static IMP make_set_pso_hook(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    return imp_implementationWithBlock(^(id self, id<MTLRenderPipelineState> pso) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        if (orig != NULL) hooked_set_pso(self, sel, pso, orig);
    });
}

static IMP make_end_encoding_hook(SEL sel, const _Atomic(uintptr_t) *orig_slot)
{
    return imp_implementationWithBlock(^(id self) {
        IMP orig = (IMP)atomic_load_explicit(orig_slot, memory_order_acquire);
        if (orig != NULL) hooked_end_encoding(self, sel, orig);
    });
}

static void ensure_encoder_hooked(id encoder)
{
    if (encoder == nil) return;
    Class cls = object_getClass(encoder);
    if (cls == Nil) return;

    const void *cls_ptr = (__bridge const void *)cls;
    size_t count = atomic_load_explicit(&g_encoder_hook_count, memory_order_acquire);
    if (gluon_class_hook_lookup_published(g_encoder_hook_storage, count, cls_ptr, NULL)) return;
    if (count >= GLUON_MAX_HOOKED_CLASSES) {
        gluon_overlay_log_overflow_once(&g_logged_encoder_hook_full, "pipeline: encoder class table",
                                        GLUON_MAX_HOOKED_CLASSES);
        return;
    }

    os_unfair_lock_lock(&g_pipe_lock);
    if (g_encoder_hook_table.entries == NULL) {
        gluon_class_hook_table_init(&g_encoder_hook_table, g_encoder_hook_storage, GLUON_MAX_HOOKED_CLASSES);
    }
    const GluonObjcClassHookSpec specs[] = {
        {@selector(setRenderPipelineState:), make_set_pso_hook, ENCODER_SLOT_SET_PSO},
        {@selector(endEncoding), make_end_encoding_hook, ENCODER_SLOT_END_ENCODING},
    };
    bool overflow = false;
    (void)gluon_objc_hook_class_slots_all(&g_encoder_hook_table, cls, specs, 2, &overflow);
    atomic_store_explicit(&g_encoder_hook_count, g_encoder_hook_table.count, memory_order_release);
    os_unfair_lock_unlock(&g_pipe_lock);
    if (overflow) {
        gluon_overlay_log_overflow_once(&g_logged_encoder_hook_full, "pipeline: encoder class table",
                                        GLUON_MAX_HOOKED_CLASSES);
    }
}

static id<MTLRenderCommandEncoder> hooked_render_encoder(id self, SEL _cmd, MTLRenderPassDescriptor *desc)
{
    IMP orig = (IMP)atomic_load_explicit(&g_orig_render_encoder, memory_order_acquire);
    if (orig == NULL) return nil;
    id<MTLRenderCommandEncoder> encoder = ((id<MTLRenderCommandEncoder>(*)(
        id, SEL, MTLRenderPassDescriptor *))orig)(self, _cmd, desc);
    if (gluon_pipeline_tracking_is_active(&g_tracking_state) && encoder != nil && desc != nil) {
        id<MTLTexture> tex = desc.colorAttachments[0].texture;
        if (tex != nil) record_encoder_format((__bridge const void *)encoder, (uint32_t)tex.pixelFormat);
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
    bool ok = true;
    ok &= gluon_objc_hook_atomic(dev_cls, @selector(newLibraryWithSource:options:error:),
                                 (IMP)hooked_new_library_with_source, &g_orig_new_lib);
    ok &= gluon_objc_hook_atomic(dev_cls, @selector(newRenderPipelineStateWithDescriptor:error:),
                                 (IMP)hooked_new_pso, &g_orig_new_pso);

    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    if (cb != nil) {
        ok &= gluon_objc_hook_atomic([cb class], @selector(renderCommandEncoderWithDescriptor:),
                                     (IMP)hooked_render_encoder, &g_orig_render_encoder);
    }

    gluon_overlay_log("pipeline: hooks %s on %s", ok ? "installed" : "partially failed", class_getName(dev_cls));
}
