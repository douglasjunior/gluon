#include "features/compat_webui_layout.h"

#include <stdbool.h>
#include <stdio.h>
#include <string.h>

enum {
    /* More entries than any real Steam install has; a larger count means the offsets are wrong. */
    MAX_APP_MAPPINGS = 4096,
    OBJECT_ALIGNMENT_MASK = 0x7,
};

/* User-space addresses on arm64 macOS lie between the zero page and the 48-bit address limit. */
static const uintptr_t k_min_user_address = (uintptr_t)1 << 16;
static const uintptr_t k_max_user_address = (uintptr_t)1 << 48;

static bool is_user_address(uintptr_t p) {
    return p >= k_min_user_address && p < k_max_user_address;
}

static bool is_object_address(uintptr_t p) {
    return is_user_address(p) && (p & OBJECT_ALIGNMENT_MASK) == 0;
}

static const char *string_field(const void *object, size_t offset) {
    if (!is_object_address((uintptr_t)object)) return "";
    const char *s = *(const char *const *)((const uint8_t *)object + offset);
    return is_user_address((uintptr_t)s) ? s : "";
}

const char *compat_webui_layout_tagged_string(uint64_t tagged_ptr, uint32_t sso_flag_offset) {
    uintptr_t p = (uintptr_t)(tagged_ptr & ~1ULL);
    if (!is_user_address(p)) return "";
    const uint8_t *s = (const uint8_t *)p;
    /* libc++ keeps short strings inline; a negative flag byte means the characters live on the heap. */
    if ((int8_t)s[sso_flag_offset] < 0) {
        const char *heap = *(const char *const *)s;
        return is_user_address((uintptr_t)heap) ? heap : "";
    }
    return (const char *)s;
}

void compat_webui_layout_mapped_tool(const void *compat_mgr, uint32_t mappings_map_offset,
                                     const CompatWebuiUnverifiedLayout *layout, uint32_t appid, char *out,
                                     size_t out_size) {
    out[0] = '\0';
    if (!is_object_address((uintptr_t)compat_mgr)) return;
    const uint8_t *map = (const uint8_t *)compat_mgr + mappings_map_offset;
    const uint8_t *nodes = *(const uint8_t *const *)(map + layout->map_nodes_offset);
    int32_t count = *(const int32_t *)(map + layout->map_count_offset);
    if (!is_object_address((uintptr_t)nodes) || count <= 0 || count > MAX_APP_MAPPINGS) return;

    for (int32_t i = 0; i < count; i++) {
        const uint8_t *node = nodes + (size_t)i * layout->map_node_stride;
        uint32_t key = *(const uint32_t *)(node + layout->map_node_key_offset);
        const void *mapping = *(const void *const *)(node + layout->map_node_val_offset);
        if (key != appid || !is_object_address((uintptr_t)mapping)) continue;
        const char *name = string_field(mapping, layout->mapping_name_offset);
        if (name[0] != '\0') {
            snprintf(out, out_size, "%s", name);
            return;
        }
    }
}

size_t compat_webui_layout_tools(const void *compat_mgr, uint32_t tools_vec_offset,
                                 const CompatWebuiUnverifiedLayout *layout, const char *default_tool,
                                 const char *selected_tool, CompatToolEntry *entries, size_t max_entries) {
    if (!is_object_address((uintptr_t)compat_mgr)) return 0;
    const uint8_t *vec = (const uint8_t *)compat_mgr + tools_vec_offset;
    const uint8_t *elems = *(const uint8_t *const *)(vec + layout->tools_vec_elems_offset);
    int32_t count = *(const int32_t *)(vec + layout->tools_vec_count_offset);
    if (!is_object_address((uintptr_t)elems) || count <= 0 || (size_t)count > max_entries) return 0;

    const char *active = selected_tool[0] != '\0' ? selected_tool : default_tool;
    size_t n = 0;
    for (int32_t i = 0; i < count; i++) {
        const uint8_t *tool = elems + (size_t)i * layout->tool_entry_stride;
        const char *name = string_field(tool, layout->tool_name_offset);
        if (name[0] == '\0') continue;
        const char *display = string_field(tool, layout->tool_display_name_offset);
        entries[n] = (CompatToolEntry){
            .name = name,
            .display_name = display[0] != '\0' ? display : name,
            .is_default = strcmp(name, default_tool) == 0,
            .is_active = strcmp(name, active) == 0,
            /* Gluon's tools are current and meant for these games. */
        };
        n++;
    }
    return n;
}
