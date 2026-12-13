#include "features/ceg_servicecall.h"

#include <stdio.h>

bool ceg_is_windows_module(const uint8_t *data, size_t size) {
    return data && size >= 2 && data[0] == 'M' && data[1] == 'Z';
}

bool ceg_servicecall_file(const char *legacycompat_dir, uint32_t id, const char *ext, char *out, size_t cap) {
    if (!legacycompat_dir || legacycompat_dir[0] == '\0' || !ext) return false;
    int n = snprintf(out, cap, "%s/servicecall_%u.%s", legacycompat_dir, id, ext);
    return n > 0 && (size_t)n < cap;
}

void ceg_runfunc_args(uint32_t crc, uint32_t function, uint32_t call, uint32_t capacity,
                      char args[CEG_RUNFUNC_ARGS][CEG_RUNFUNC_ARG_BYTES]) {
    const uint32_t values[CEG_RUNFUNC_ARGS] = {crc, function, call, capacity};
    for (int i = 0; i < CEG_RUNFUNC_ARGS; i++) snprintf(args[i], CEG_RUNFUNC_ARG_BYTES, "%u", values[i]);
}

uint32_t ceg_servicecall_result(const CegCallResults *results, bool exited_ok, long out_size, uint32_t capacity) {
    if (!exited_ok || out_size < 0) return results->result_failed;
    if ((unsigned long)out_size > capacity) return results->result_too_large;
    return results->result_ok;
}
