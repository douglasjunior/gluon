#include "features/compat_proto.h"

#include <string.h>

/* Protobuf wire format. */
enum {
    PB_VARINT_PAYLOAD_MASK = 0x7f,
    PB_VARINT_CONT_BIT = 0x80,
    PB_TAG_SHIFT = 3,
    PB_WIRE_TYPE_MASK = 0x7,
    PB_WIRE_VARINT = 0,
    PB_WIRE_FIXED64 = 1,
    PB_WIRE_LENGTH_DELIM = 2,
    PB_WIRE_FIXED32 = 5,
};

/* Field numbers of the CompatManager messages (measured in steamui/sp.js, see the spec). */
enum {
    REQUEST_APPID = 1,
    SPECIFY_TOOL_NAME = 2,
    RESPONSE_TOOLS = 1,
    RESPONSE_SELECTED_TOOL = 3,
    RESPONSE_DEFAULT_TOOL = 4,
    TOOL_NAME = 1,
    TOOL_DISPLAY_NAME = 2,
    TOOL_IS_DEFAULT = 3,
    TOOL_IS_ACTIVE = 4,
    TOOL_IS_LEGACY = 5,
    TOOL_IS_INCOMPATIBLE = 6,
    TOOL_ENTRY_MAX_BYTES = 1024,
};

static uint64_t pb_tag(uint32_t field, uint32_t wire_type) {
    return ((uint64_t)field << PB_TAG_SHIFT) | wire_type;
}

typedef struct {
    uint8_t *buf;
    size_t cap;
    size_t pos;
    bool overflow;
} PbWriter;

static void pb_write_byte(PbWriter *w, uint8_t b) {
    if (w->overflow || w->pos >= w->cap) {
        w->overflow = true;
        return;
    }
    w->buf[w->pos++] = b;
}

static void pb_write_varint(PbWriter *w, uint64_t val) {
    do {
        uint8_t b = (uint8_t)(val & PB_VARINT_PAYLOAD_MASK);
        val >>= 7;
        if (val != 0) b |= PB_VARINT_CONT_BIT;
        pb_write_byte(w, b);
    } while (val != 0 && !w->overflow);
}

static void pb_write_bytes(PbWriter *w, const uint8_t *data, size_t len) {
    if (w->overflow || w->pos + len > w->cap) {
        w->overflow = true;
        return;
    }
    if (len > 0) memcpy(w->buf + w->pos, data, len);
    w->pos += len;
}

static void pb_write_string_field(PbWriter *w, uint32_t field_num, const char *str) {
    if (!str || str[0] == '\0') return;
    size_t len = strlen(str);
    pb_write_varint(w, pb_tag(field_num, PB_WIRE_LENGTH_DELIM));
    pb_write_varint(w, (uint64_t)len);
    pb_write_bytes(w, (const uint8_t *)str, len);
}

static void pb_write_bool_field(PbWriter *w, uint32_t field_num, bool val) {
    if (!val) return;
    pb_write_varint(w, pb_tag(field_num, PB_WIRE_VARINT));
    pb_write_varint(w, 1u);
}

static bool pb_read_varint(const uint8_t *data, size_t len, size_t *pos, uint64_t *out_val) {
    uint64_t val = 0;
    int shift = 0;
    while (*pos < len && shift < 64) {
        uint8_t b = data[(*pos)++];
        val |= (uint64_t)(b & PB_VARINT_PAYLOAD_MASK) << shift;
        if ((b & PB_VARINT_CONT_BIT) == 0) {
            *out_val = val;
            return true;
        }
        shift += 7;
    }
    return false;
}

static bool pb_skip_field(const uint8_t *data, size_t len, size_t *pos, uint32_t wire_type) {
    uint64_t v = 0;
    switch (wire_type) {
        case PB_WIRE_VARINT:
            return pb_read_varint(data, len, pos, &v);
        case PB_WIRE_FIXED64:
            if (*pos + 8 > len) return false;
            *pos += 8;
            return true;
        case PB_WIRE_LENGTH_DELIM:
            if (!pb_read_varint(data, len, pos, &v)) return false;
            if (v > len - *pos) return false;
            *pos += (size_t)v;
            return true;
        case PB_WIRE_FIXED32:
            if (*pos + 4 > len) return false;
            *pos += 4;
            return true;
        default:
            return false;
    }
}

bool compat_proto_decode_get_tools_req(const uint8_t *data, size_t len, uint32_t *out_appid) {
    if (!out_appid) return false;
    *out_appid = 0;
    if (!data && len > 0) return false;

    size_t pos = 0;
    while (pos < len) {
        uint64_t tag = 0;
        if (!pb_read_varint(data, len, &pos, &tag)) return false;
        uint32_t field = (uint32_t)(tag >> PB_TAG_SHIFT);
        uint32_t wire = (uint32_t)(tag & PB_WIRE_TYPE_MASK);
        if (field == REQUEST_APPID && wire == PB_WIRE_VARINT) {
            uint64_t v = 0;
            if (!pb_read_varint(data, len, &pos, &v)) return false;
            *out_appid = (uint32_t)v;
        } else {
            if (!pb_skip_field(data, len, &pos, wire)) return false;
        }
    }
    return true;
}

bool compat_proto_decode_specify_req(const uint8_t *data, size_t len, uint32_t *out_appid, char *out_tool,
                                     size_t out_tool_size) {
    if (!out_appid || !out_tool || out_tool_size == 0) return false;
    *out_appid = 0;
    out_tool[0] = '\0';
    if (!data && len > 0) return false;

    size_t pos = 0;
    while (pos < len) {
        uint64_t tag = 0;
        if (!pb_read_varint(data, len, &pos, &tag)) return false;
        uint32_t field = (uint32_t)(tag >> PB_TAG_SHIFT);
        uint32_t wire = (uint32_t)(tag & PB_WIRE_TYPE_MASK);
        if (field == REQUEST_APPID && wire == PB_WIRE_VARINT) {
            uint64_t v = 0;
            if (!pb_read_varint(data, len, &pos, &v)) return false;
            *out_appid = (uint32_t)v;
        } else if (field == SPECIFY_TOOL_NAME && wire == PB_WIRE_LENGTH_DELIM) {
            uint64_t slen = 0;
            if (!pb_read_varint(data, len, &pos, &slen)) return false;
            if (slen > len - pos) return false;
            size_t copy_len = (size_t)slen < out_tool_size - 1 ? (size_t)slen : out_tool_size - 1;
            if (copy_len > 0) memcpy(out_tool, data + pos, copy_len);
            out_tool[copy_len] = '\0';
            pos += (size_t)slen;
        } else {
            if (!pb_skip_field(data, len, &pos, wire)) return false;
        }
    }
    return true;
}

int compat_proto_encode_get_tools_resp(uint8_t *out_buf, size_t out_cap, const CompatToolEntry *tools,
                                       size_t tool_count, const char *selected_tool, const char *default_tool) {
    if (!out_buf || out_cap == 0) return -1;
    PbWriter w = { .buf = out_buf, .cap = out_cap, .pos = 0, .overflow = false };

    for (size_t i = 0; i < tool_count; i++) {
        uint8_t item_buf[TOOL_ENTRY_MAX_BYTES];
        PbWriter iw = { .buf = item_buf, .cap = sizeof(item_buf), .pos = 0, .overflow = false };
        pb_write_string_field(&iw, TOOL_NAME, tools[i].name);
        pb_write_string_field(&iw, TOOL_DISPLAY_NAME, tools[i].display_name);
        pb_write_bool_field(&iw, TOOL_IS_DEFAULT, tools[i].is_default);
        pb_write_bool_field(&iw, TOOL_IS_ACTIVE, tools[i].is_active);
        pb_write_bool_field(&iw, TOOL_IS_LEGACY, tools[i].is_legacy);
        pb_write_bool_field(&iw, TOOL_IS_INCOMPATIBLE, tools[i].is_incompatible);
        if (iw.overflow) return -1;

        pb_write_varint(&w, pb_tag(RESPONSE_TOOLS, PB_WIRE_LENGTH_DELIM));
        pb_write_varint(&w, (uint64_t)iw.pos);
        pb_write_bytes(&w, item_buf, iw.pos);
    }

    pb_write_string_field(&w, RESPONSE_SELECTED_TOOL, selected_tool);
    pb_write_string_field(&w, RESPONSE_DEFAULT_TOOL, default_tool);
    if (w.overflow) return -1;
    return (int)w.pos;
}
