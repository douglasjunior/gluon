#ifndef GLUON_COMPAT_PROTO_H
#define GLUON_COMPAT_PROTO_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    const char *name;
    const char *display_name;
    bool is_default;
    bool is_active;
} CompatToolEntry;

/* Decode the CompatManager requests Gluon answers; false when the message is malformed. tool must have room for at
 * least the terminating NUL; a longer name is truncated to tool_size - 1 bytes. */
bool compat_proto_decode_get_tools_req(const uint8_t *data, size_t len, uint32_t *appid);
bool compat_proto_decode_specify_req(const uint8_t *data, size_t len, uint32_t *appid, char *tool, size_t tool_size);

/* Encodes CCompatManager_GetCompatTools_Response into out_buf. Returns encoded byte count, or -1 on error. */
int compat_proto_encode_get_tools_resp(uint8_t *out_buf, size_t out_cap, const CompatToolEntry *tools,
                                       size_t tool_count, const char *selected_tool, const char *default_tool);

#endif
