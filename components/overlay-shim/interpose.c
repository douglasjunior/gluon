#include "interpose.h"
#include "macho_rebind.h"
#include "overlay_limits.h"
#include "overlay_log.h"

#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

typedef struct {
    const void *replacement;
    const void *replacee;
} InterposePair;

/* Filled once by gluon_overlay_collect_interposes before the add-image callback is registered, then only read. */
static GluonRebinding g_entries[GLUON_MAX_INTERPOSE_ENTRIES];
static size_t g_entry_count = 0;
static _Atomic(uintptr_t) g_cgl_flush_drawable = 0;
static atomic_bool g_logged_interpose_full = false;

static bool has_prefix(const char *s, const char *prefix) {
    return strncmp(s, prefix, strlen(prefix)) == 0;
}

/* The overlay and the shim themselves must keep calling the real functions. */
static bool is_excluded_image(const char *path) {
    if (path == NULL) return true;
    if (has_prefix(path, "/System/Library/") || has_prefix(path, "/usr/lib/")) return true;
    return strstr(path, "gameoverlayrenderer") != NULL || strstr(path, "libgluon_overlay_shim") != NULL;
}

void gluon_overlay_interpose_on_image(const struct mach_header *mh, intptr_t slide) {
    Dl_info di;
    if (dladdr(mh, &di) == 0 || is_excluded_image(di.dli_fname)) return;
    /* Nothing to walk the image for when the overlay resolved no interposes. */
    if (g_entry_count > 0) gluon_macho_rebind((const struct mach_header_64 *)mh, slide, g_entries, g_entry_count);
}

static const struct mach_header_64 *find_overlay_header(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name != NULL && strstr(name, "gameoverlayrenderer") != NULL) {
            return (const struct mach_header_64 *)_dyld_get_image_header(i);
        }
    }
    return NULL;
}

static size_t collect_entries(const InterposePair *pairs, size_t pair_count) {
    g_entry_count = 0;
    atomic_store_explicit(&g_cgl_flush_drawable, 0, memory_order_release);

    for (size_t i = 0; i < pair_count; i++) {
        if (g_entry_count >= GLUON_MAX_INTERPOSE_ENTRIES) {
            gluon_overlay_log_overflow_once(&g_logged_interpose_full, "interpose: entry table",
                                            GLUON_MAX_INTERPOSE_ENTRIES, "the remaining entries are not applied");
            break;
        }
        Dl_info di;
        if (pairs[i].replacement == NULL || pairs[i].replacee == NULL) continue;
        if (dladdr(pairs[i].replacee, &di) == 0 || di.dli_sname == NULL) continue;

        g_entries[g_entry_count].symbol = di.dli_sname;
        g_entries[g_entry_count].replacement = pairs[i].replacement;
        if (strcmp(di.dli_sname, "CGLFlushDrawable") == 0) {
            atomic_store_explicit(&g_cgl_flush_drawable, (uintptr_t)pairs[i].replacement, memory_order_release);
        }
        g_entry_count++;
    }
    return g_entry_count;
}

void gluon_overlay_collect_interposes(void) {
    const struct mach_header_64 *overlay_mh = find_overlay_header();
    if (overlay_mh == NULL) {
        gluon_overlay_log("interpose: gameoverlayrenderer.dylib not loaded; skipping");
        return;
    }

    unsigned long sec_size = 0;
    const uint8_t *sec_data = getsectiondata(overlay_mh, "__DATA", "__interpose", &sec_size);
    if (sec_data == NULL) sec_data = getsectiondata(overlay_mh, "__DATA_CONST", "__interpose", &sec_size);
    if (sec_data == NULL || sec_size < sizeof(InterposePair)) {
        gluon_overlay_log("interpose: no __interpose section found");
        return;
    }

    const InterposePair *pairs = (const InterposePair *)sec_data;
    size_t pair_count = sec_size / sizeof(InterposePair);

    size_t count = collect_entries(pairs, pair_count);
    gluon_overlay_log(count ? "interpose: %zu entries to apply" : "interpose: no symbols resolved", count);
}

void *gluon_overlay_get_cgl_flush_drawable(void) {
    return (void *)atomic_load_explicit(&g_cgl_flush_drawable, memory_order_acquire);
}
