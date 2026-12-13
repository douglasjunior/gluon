#include "features/steamservice_features.h"

#include "core/enabler_hooks.h"
#include "core/enabler_io.h"
#include "core/enabler_log.h"
#include "core/enabler_report.h"
#include "features/ceg_run.h"
#include "features/ceg_servicecall.h"
#include "locator/steamservice_locate.h"

#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const char k_feature[] = "ceg_servicecall";

enum { CEG_MAX_WINDOWS_MODULES = 32 };

typedef bool (*AddModuleFn)(void *manager, uint32_t crc, const void *data, uint32_t size);
typedef uint32_t (*CallFunctionFn)(void *manager, uint32_t crc, uint32_t flags, uint64_t x3, uint64_t x4,
                                   uint64_t function, uint64_t call, const void *in, uint32_t in_size, void **out,
                                   uint32_t *out_size);
typedef bool (*ThreadProcessFn)(void *work_item);
typedef void *(*AllocatorFn)(void);
typedef void *(*AllocFn)(void *allocator, size_t size);

/* Hook state (see enabler_hooks.h): the originals and the layout are set before the hooks go live; the module list is
 * written by the thread that adds modules and read by the one that calls them, under g_modules_lock. */
static struct {
    AddModuleFn orig_add;
    CallFunctionFn orig_call;
    ThreadProcessFn orig_work;
    AllocatorFn allocator;
    CegServicecallAnchor layout;
    CegCallResults results;
} g_svc;
static pthread_mutex_t g_modules_lock = PTHREAD_MUTEX_INITIALIZER;
static uint32_t g_windows_modules[CEG_MAX_WINDOWS_MODULES];
static size_t g_windows_module_count;

static void remember_windows_module(uint32_t crc) {
    pthread_mutex_lock(&g_modules_lock);
    bool known = false;
    for (size_t i = 0; i < g_windows_module_count && !known; i++) known = g_windows_modules[i] == crc;
    bool full = !known && g_windows_module_count >= CEG_MAX_WINDOWS_MODULES;
    if (!known && !full) g_windows_modules[g_windows_module_count++] = crc;
    pthread_mutex_unlock(&g_modules_lock);
    if (full)
        gluon_log_warn("ceg_servicecall: more than %d Windows modules; %x keeps Steam's path", CEG_MAX_WINDOWS_MODULES,
                       crc);
}

static bool is_windows_module(uint32_t crc) {
    pthread_mutex_lock(&g_modules_lock);
    bool known = false;
    for (size_t i = 0; i < g_windows_module_count && !known; i++) known = g_windows_modules[i] == crc;
    pthread_mutex_unlock(&g_modules_lock);
    return known;
}

/* Writes through a new temporary file next to path, then renames it over path. */
static bool write_file(const char *path, const void *data, size_t size) {
    static _Atomic unsigned g_temp_counter;
    char temp[PATH_MAX];
    unsigned n = atomic_fetch_add(&g_temp_counter, 1);
    if (snprintf(temp, sizeof(temp), "%s.%d.%u.tmp", path, (int)getpid(), n) >= (int)sizeof(temp)) return false;
    int fd = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0644);
    if (fd < 0) return false;
    const uint8_t *p = data;
    size_t left = size;
    while (left > 0) {
        ssize_t n = write(fd, p, left);
        if (n <= 0) break;
        p += n;
        left -= (size_t)n;
    }
    bool ok = close(fd) == 0 && left == 0 && rename(temp, path) == 0;
    if (!ok) unlink(temp);
    return ok;
}

/* Steam keeps the module; a Windows one is also written where steamservice.exe /runfunc loads it. */
static bool hook_add(void *manager, uint32_t crc, const void *data, uint32_t size) {
    bool added = g_svc.orig_add(manager, crc, data, size);
    gluon_log_info("ceg_servicecall: module %x added (%u bytes, %s)", crc, size,
                   ceg_is_windows_module(data, size) ? "Windows" : "not Windows");
    if (added && ceg_is_windows_module(data, size)) {
        char dll[PATH_MAX];
        if (ceg_servicecall_file(ceg_legacycompat_dir(), crc, "dll", dll, sizeof(dll)) && write_file(dll, data, size)) {
            remember_windows_module(crc);
            gluon_log_info("ceg_servicecall: Windows module %x kept for steamservice.exe", crc);
        } else {
            gluon_log_warn("ceg_servicecall: could not write Windows module %x", crc);
        }
    }
    return added;
}

/* Copies servicecall_<call>.out into the output buffer; returns its size, or -1 when it cannot be read. */
static long read_output(const char *path, uint8_t *out, uint32_t capacity) {
    struct stat st;
    if (stat(path, &st) != 0) return -1;
    if (st.st_size == 0) return 0;
    if ((unsigned long long)st.st_size > capacity) return (long)st.st_size;
    size_t size = 0;
    char *data = enabler_read_file_bounded(path, capacity, &size);
    if (!data) return -1;
    memcpy(out, data, size);
    free(data);
    return (long)size;
}

/* What Steam for Linux does for a Windows module: steamservice.exe /runfunc under the compatibility tool, with the
 * input and output in servicecall files. Like Steam's CallFunction, it allocates *out through Steam's allocator on
 * every path and leaves it to the caller, which frees it; *out_size is the output length, 0 on failure. A failed run
 * returns Steam for Linux's result for it (the anchor file's unverified result_failed). */
static uint32_t call_windows_module(uint32_t crc, uint32_t function, uint32_t call, const void *in, uint32_t in_size,
                                    void **out, uint32_t *out_size) {
    uint32_t capacity = *out_size;
    *out_size = 0;
    void *allocator = g_svc.allocator();
    AllocFn alloc = allocator ? ((AllocFn *)*(void **)allocator)[g_svc.layout.alloc_slot_offset / sizeof(void *)] : 0;
    *out = alloc && capacity ? alloc(allocator, capacity) : NULL;
    if (capacity && !*out) return g_svc.results.result_failed;
    if (*out) memset(*out, 0, capacity);

    CegGame game;
    char input[PATH_MAX], output[PATH_MAX];
    const char *dir = ceg_legacycompat_dir();
    if (!ceg_game_get(&game) || !ceg_servicecall_file(dir, call, "in", input, sizeof(input)) ||
        !ceg_servicecall_file(dir, call, "out", output, sizeof(output)) || !write_file(input, in, in_size)) {
        gluon_log_warn("ceg_servicecall: module %x call %u: no CEG game or servicecall files", crc, call);
        return g_svc.results.result_failed;
    }
    unlink(output);
    char numbers[CEG_RUNFUNC_ARGS][CEG_RUNFUNC_ARG_BYTES];
    ceg_runfunc_args(crc, function, call, capacity, numbers);
    const char *const args[] = {"/runfunc", numbers[0], numbers[1], numbers[2], numbers[3]};
    bool exited = ceg_run_steamservice(&game, args, 5);
    long size = exited ? read_output(output, *out, capacity) : -1;
    unlink(input);
    unlink(output);

    uint32_t result = ceg_servicecall_result(&g_svc.results, exited, size, capacity);
    if (result == g_svc.results.result_ok) *out_size = (uint32_t)size;
    gluon_log_info("ceg_servicecall: app %u module %x function %u call %u: result %u, %ld bytes", game.appid, crc,
                   function, call, result, size);
    return result;
}

/* Takes CallFunction's own eleven parameters: a hook has the hooked function's signature. */
// NOLINTNEXTLINE(readability-function-size)
static uint32_t hook_call(void *manager, uint32_t crc, uint32_t flags, uint64_t x3, uint64_t x4, uint64_t function,
                          uint64_t call, const void *in, uint32_t in_size, void **out, uint32_t *out_size) {
    if (!is_windows_module(crc)) {
        return g_svc.orig_call(manager, crc, flags, x3, x4, function, call, in, in_size, out, out_size);
    }
    return call_windows_module(crc, (uint32_t)function, (uint32_t)call, in, in_size, out, out_size);
}

/* A call queued for the compatibility tool goes to CallFunction instead of macOS Steam's stub: there a Windows module
 * runs through steamservice.exe and a missing one gets Steam's "not loaded" result, so the server sends it. */
static bool hook_work(void *work_item) {
    uint32_t *flags = (uint32_t *)((uint8_t *)work_item + g_svc.layout.work_flags_offset);
    *flags &= ~(1u << g_svc.layout.compat_call_bit);
    return g_svc.orig_work(work_item);
}

void feat_ceg_servicecall_refuse(const EnablerConfig *cfg, const char *reason) {
    if (enabler_report_if_disabled(cfg, k_feature)) return;
    enabler_report_failed(cfg, k_feature, reason);
}

void feat_ceg_servicecall_init(const EnablerConfig *cfg, const AnchorDB *db, const MachoImage *svc) {
    if (enabler_report_if_disabled(cfg, k_feature)) return;
    char detail[256];
    if (!ceg_run_init(cfg, detail, sizeof(detail))) {
        enabler_report_failed(cfg, k_feature, detail);
        return;
    }
    CegServicecallLoc loc;
    const char *failure = steamservice_locate_ceg_servicecall(svc, &db->ceg_servicecall, &loc);
    if (failure) {
        enabler_report_failed(cfg, k_feature, failure);
        return;
    }
    g_svc.layout = db->ceg_servicecall;
    g_svc.results = (CegCallResults){.result_ok = db->ceg_servicecall.result_ok,
                                     .result_failed = db->ceg_servicecall.unverified_layout.result_failed,
                                     .result_too_large = db->ceg_servicecall.result_too_large};
    g_svc.allocator = (AllocatorFn)macho_image_ptr(svc, loc.allocator_vm);
    const EnablerHookSpec specs[] = {
        {macho_image_ptr(svc, loc.add_vm), (void *)hook_add, (void **)&g_svc.orig_add, "AddModule"},
        {macho_image_ptr(svc, loc.call_vm), (void *)hook_call, (void **)&g_svc.orig_call, "CallFunction"},
        {macho_image_ptr(svc, loc.work_vm), (void *)hook_work, (void **)&g_svc.orig_work, "ThreadProcess"},
    };
    if (!enabler_install_hooks(specs, 3, detail, sizeof(detail))) {
        enabler_report_failed(cfg, k_feature, detail);
        return;
    }
    snprintf(detail, sizeof(detail), "AddModule at 0x%llx, CallFunction at 0x%llx, ThreadProcess at 0x%llx",
             (unsigned long long)loc.add_vm, (unsigned long long)loc.call_vm, (unsigned long long)loc.work_vm);
    enabler_report_ok(cfg, k_feature, detail);
}
