#include "features/steamclient_features.h"

#include "core/enabler_hooks.h"
#include "gluon_status_jsonl.h"

#include <stdio.h>
#include <string.h>

/* THROWAWAY measurement probe (branch probe/ceg-drm-result), not production code. The anchors live here instead of
 * in the anchor file on purpose, to keep the schema untouched. */
static const char k_finish_string[] = "OnDRMDownloadJobFinish: %u (%s)";
static const char k_finish_confirm_string[] = "CDRM::OnDRMDownloadJobFinish: job index missing for appID %u";
static const char k_request_prefix[] = "RequestCustomBinary:";
static const char k_finish_prefix[] = "OnDRMDownloadJobFinish:";
enum { PROBE_PROLOGUE_BACK = 128, PROBE_FUNC_WINDOW = 512, PROBE_LOG_SCAN = 32, PROBE_MAX_XREFS = 16 };
enum { MOV_W2_ZERO = 0x52800002u, MOV_W3_ZERO = 0x52800003u };

static struct {
    void (*orig_finish)(void *drm, const char *target_pe, uint32_t appid, int result);
    void (*orig_log_line)(void *log, const char *msg, int a, int b);
    char status_file[512];
    char steam_build[64];
    uint64_t finish_vm;
    uint64_t log_vm;
    const char *failure;
} g_probe;

static void probe_write(const char *what, const char *target_pe, long appid, long result, const char *msg) {
    char tpe[256], m[1024], iso[32], build[64], w[64], line[1800];
    gluon_json_escape(target_pe, tpe, sizeof(tpe));
    gluon_json_escape(msg, m, sizeof(m));
    gluon_json_escape(g_probe.steam_build, build, sizeof(build));
    gluon_json_escape(what, w, sizeof(w));
    gluon_iso_utc_now(iso, sizeof(iso));
    int n = snprintf(line, sizeof(line),
                     "{\"source\":\"enabler\",\"event\":\"probe\",\"probe\":\"%s\",\"steam_build\":\"%s\","
                     "\"target_pe\":\"%s\",\"appid\":%ld,\"result\":%ld,\"msg\":\"%s\",\"time\":\"%s\"}\n",
                     w, build, tpe, appid, result, m, iso);
    if (n <= 0 || (size_t)n >= sizeof(line)) return;
    fprintf(stderr, "drm_probe: %s target_pe=\"%s\" appid=%ld result=%ld msg=\"%s\"\n", what,
            target_pe ? target_pe : "", appid, result, msg ? msg : "");
    gluon_status_write_line(g_probe.status_file, line, (size_t)n, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC);
}

static void hook_finish(void *drm, const char *target_pe, uint32_t appid, int result) {
    probe_write("OnDRMDownloadJobFinish", target_pe, (long)appid, (long)result, "");
    g_probe.orig_finish(drm, target_pe, appid, result);
}

static void hook_log_line(void *log, const char *msg, int a, int b) {
    if (msg && (strncmp(msg, k_request_prefix, sizeof(k_request_prefix) - 1) == 0 ||
                strncmp(msg, k_finish_prefix, sizeof(k_finish_prefix) - 1) == 0)) {
        probe_write("log_line", "", 0, 0, msg);
    }
    g_probe.orig_log_line(log, msg, a, b);
}

static bool references_in_range(const MachoImage *sc, uint64_t str_vm, uint64_t lo, uint64_t hi) {
    uint64_t pcs[PROBE_MAX_XREFS];
    size_t n = macho_find_adrp_add_xrefs(sc->text, sc->text_size, sc->text_vmaddr, str_vm, pcs, PROBE_MAX_XREFS);
    for (size_t i = 0; i < n; i++) {
        if (pcs[i] >= lo && pcs[i] < hi) return true;
    }
    return false;
}

static const char *locate(const MachoImage *sc) {
    uint64_t xref = 0;
    uint64_t func = macho_image_find_func_by_string(sc, k_finish_string, PROBE_PROLOGUE_BACK, &xref);
    if (!func) return "finish anchor not found";
    uint64_t confirm = macho_image_find_string(sc, k_finish_confirm_string);
    if (!confirm || !references_in_range(sc, confirm, func, func + PROBE_FUNC_WINDOW)) {
        return "finish function does not reference the job index string";
    }
    g_probe.finish_vm = func;

    /* After the xref: the first bl formats the line, the second (with w2 = w3 = 0 set just before) logs it. */
    int bl_seen = 0;
    uint64_t text_end = sc->text_vmaddr + sc->text_size;
    for (uint64_t pc = xref; pc < xref + PROBE_LOG_SCAN * ARM64_INSN_BYTES && pc + ARM64_INSN_BYTES <= text_end;
         pc += ARM64_INSN_BYTES) {
        uint64_t target = 0;
        if (!macho_decode_bl(macho_read_u32_vm(sc, pc), pc, &target)) continue;
        if (++bl_seen < 2) continue;
        if (macho_read_u32_vm(sc, pc - 2 * ARM64_INSN_BYTES) != MOV_W2_ZERO ||
            macho_read_u32_vm(sc, pc - ARM64_INSN_BYTES) != MOV_W3_ZERO) {
            return "log call shape not recognised";
        }
        g_probe.log_vm = target;
        return NULL;
    }
    return "log call not found";
}

static const char *not_located(const SteamclientCtx *ctx) {
    g_probe.failure = locate(&ctx->sc);
    return g_probe.failure;
}

static bool install(const EnablerConfig *cfg, SteamclientCtx *ctx, char *detail, size_t detail_cap) {
    snprintf(g_probe.status_file, sizeof(g_probe.status_file), "%s", cfg->status_file);
    snprintf(g_probe.steam_build, sizeof(g_probe.steam_build), "%s", cfg->steam_build);
    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, g_probe.finish_vm), (void *)hook_finish, (void **)&g_probe.orig_finish,
         "OnDRMDownloadJobFinish"},
        {macho_image_ptr(&ctx->sc, g_probe.log_vm), (void *)hook_log_line, (void **)&g_probe.orig_log_line,
         "CLogFile::LogLine"},
    };
    if (!enabler_install_hooks(specs, 2, detail, detail_cap)) return false;
    snprintf(detail, detail_cap, "finish at 0x%llx, log line at 0x%llx", (unsigned long long)g_probe.finish_vm,
             (unsigned long long)g_probe.log_vm);
    return true;
}

const SteamclientFeature feat_drm_probe = {"drm_probe", NULL, not_located, install};
