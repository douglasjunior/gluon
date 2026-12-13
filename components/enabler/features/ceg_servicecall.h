#ifndef GLUON_CEG_SERVICECALL_H
#define GLUON_CEG_SERVICECALL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Steam's service calls for Windows modules. During a CEG download Valve's server sends a service module (a Windows
 * DLL) and asks Steam to call a function in it. macOS Steam can only load Mach-O modules. Steam for Linux writes the
 * module to `legacycompat/servicecall_<crc>.dll` and the input to `servicecall_<call>.in`, runs
 * `legacycompat/steamservice.exe /runfunc <crc> <function> <call> <capacity>` under the compatibility tool and returns
 * the bytes it writes to `servicecall_<call>.out`. These helpers are that path's side-effect-free parts. */

/* A Windows (PE) module starts with the DOS header magic. */
bool ceg_is_windows_module(const uint8_t *data, size_t size);

/* `<legacycompat dir>/servicecall_<id>.<ext>`. False when it does not fit. */
bool ceg_servicecall_file(const char *legacycompat_dir, uint32_t id, const char *ext, char *out, size_t cap);

/* The four `/runfunc` arguments, each a decimal number, written into args (one buffer of CEG_RUNFUNC_ARG_BYTES each).
 */
enum { CEG_RUNFUNC_ARGS = 4, CEG_RUNFUNC_ARG_BYTES = 16 };
void ceg_runfunc_args(uint32_t crc, uint32_t function, uint32_t call, uint32_t capacity,
                      char args[CEG_RUNFUNC_ARGS][CEG_RUNFUNC_ARG_BYTES]);

/* What a call returns, as Steam for Linux decides it: result_failed when steamservice.exe did not exit with 0 or the
 * output could not be read (out_size < 0), result_too_large when the output exceeds the caller's capacity, otherwise
 * result_ok. */
typedef struct {
    uint32_t result_ok;
    uint32_t result_failed;
    uint32_t result_too_large;
} CegCallResults;
uint32_t ceg_servicecall_result(const CegCallResults *results, bool exited_ok, long out_size, uint32_t capacity);

#endif
