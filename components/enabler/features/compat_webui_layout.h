#ifndef GLUON_COMPAT_WEBUI_LAYOUT_H
#define GLUON_COMPAT_WEBUI_LAYOUT_H

#include "features/compat_proto.h"

#include <stddef.h>
#include <stdint.h>

/* Reads Steam's in-memory compatibility state. These functions only read the memory they are given, so tests can run
 * them on synthetic objects. Before following a pointer they check that it is an aligned user-space address, which
 * turns NULL and small or garbage values from a wrong offset into empty results; they cannot tell whether the address
 * is mapped. No code confirms the offsets that come from the anchor file (its unverified_layout), so on a build the
 * reference was not tested on, one that moved can still crash Steam. */

/* Where the tools are in the compatibility manager and how a tool entry is laid out; the locator reads all of it from
 * Steam's code. */
typedef struct {
    uint32_t vec_offset;   /* m_vecCompatTools */
    uint32_t elems_offset; /* of the pointer to the entries, in the vector */
    uint32_t count_offset; /* of the entry count, in the vector */
    uint32_t entry_stride;
    uint32_t name_offset;
    uint32_t display_name_offset;
} CompatToolsLayout;

/* Where the app mappings are in the compatibility manager and how a node of the map is laid out. The locator reads
 * these from Steam's code, except key_offset and name_offset, which come from the anchor file. */
typedef struct {
    uint32_t map_offset; /* m_mapAppMappings */
    uint32_t nodes_offset;
    uint32_t count_offset;
    uint32_t node_stride;
    uint32_t key_offset;
    uint32_t val_offset;
    uint32_t name_offset; /* of the tool name in a mapping */
} CompatMappingsLayout;

/* Name of the tool mapped to appid (0 = the global default), or "" when there is none. */
void compat_webui_layout_mapped_tool(const void *compat_mgr, const CompatMappingsLayout *mappings, uint32_t appid,
                                     char *out, size_t out_size);

/* Fills entries with the registered compatibility tools, marking the default and the active one. */
size_t compat_webui_layout_tools(const void *compat_mgr, const CompatToolsLayout *tools, const char *default_tool,
                                 const char *selected_tool, CompatToolEntry *entries, size_t max_entries);

/* The C string of a libc++ std::string whose address is tagged in bit 0 (as Steam stores message targets). */
const char *compat_webui_layout_tagged_string(uint64_t tagged_ptr, uint32_t sso_flag_offset);

#endif
