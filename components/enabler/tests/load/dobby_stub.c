/* Dobby's functions for the load test's build of the enabler: hooks "succeed" and no code is patched, so the test
 * needs no Dobby build and changes nothing in its own processes. */
#include "dobby.h"

int DobbyHook(void *address, void *fake_func, void **out_origin_func) {
    (void)fake_func;
    if (out_origin_func) *out_origin_func = address;
    return 0;
}

int DobbyDestroy(void *address) {
    (void)address;
    return 0;
}

int DobbyCodePatch(void *address, uint8_t *buffer, uint32_t buffer_size) {
    (void)address;
    (void)buffer;
    (void)buffer_size;
    return 0;
}
