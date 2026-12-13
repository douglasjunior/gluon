#include "features/ceg_guids.h"

#include <stdio.h>
#include <string.h>

static bool is_zero(const uint8_t *bytes, size_t size) {
    for (size_t i = 0; i < size; i++) {
        if (bytes[i] != 0) return false;
    }
    return true;
}

bool ceg_guids_parse(const uint8_t *data, size_t size, CegGuids *out) {
    memset(out, 0, sizeof(*out));
    if (!data || size < sizeof(*out)) return false;
    CegGuids guids;
    memcpy(guids.drm, data, CEG_GUID_BYTES);
    memcpy(guids.split, data + CEG_GUID_BYTES, CEG_GUID_BYTES);
    memcpy(guids.merge, data + 2 * CEG_GUID_BYTES, CEG_GUID_BYTES);
    if (is_zero(guids.drm, CEG_GUID_BYTES) || is_zero(guids.split, CEG_GUID_BYTES)) return false;
    *out = guids;
    return true;
}

static bool fits(int written, size_t cap) {
    return written > 0 && (size_t)written < cap;
}

bool ceg_guids_file_path(const char *exe, char *out, size_t cap) {
    return exe && exe[0] != '\0' && fits(snprintf(out, cap, "%s.guids", exe), cap);
}

bool ceg_compat_data_path(const char *exe, uint32_t appid, char *out, size_t cap) {
    static const char k_common[] = "/steamapps/common/";
    if (!exe) return false;
    /* The last match: a library may itself sit below a folder named steamapps/common. */
    const char *last = NULL;
    for (const char *hit = strstr(exe, k_common); hit; hit = strstr(hit + 1, k_common)) last = hit;
    if (!last) return false;
    int library_len = (int)(last - exe);
    return fits(snprintf(out, cap, "%.*s/steamapps/compatdata/%u", library_len, exe, appid), cap);
}
