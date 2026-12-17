#include "features/steamclient_features.h"

#include "core/enabler_hooks.h"
#include "core/enabler_io.h"
#include "core/enabler_log.h"
#include "features/ceg_guids.h"
#include "features/ceg_run.h"

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { CEG_GUIDS_MAX_BYTES = 4096 };

/* Hook state (see enabler_hooks.h). */
static struct {
    void (*orig_extract)(void *job);
    CegExtractAnchor anchor; /* the download flags */
    CegExtractLoc loc;       /* the offsets in the job */
} g_ceg;

/* What Steam for Linux does in this step: run Valve's steamservice.exe with /extractguids on the executable under
 * the game's compatibility tool and read the GUIDs it writes. */
static bool extract_with_steamservice(const CegGame *game, CegGuids *out) {
    char guids_file[PATH_MAX];
    if (!ceg_guids_file_path(game->exe, guids_file, sizeof(guids_file))) return false;
    unlink(guids_file);
    /* The Mac path, as Steam for Linux passes it: steamservice.exe converts it with wine_get_dos_file_name. */
    const char *const args[] = {"/extractguids", game->exe};
    bool exited = ceg_run_steamservice(game, args, 2);

    size_t size = 0;
    char *data = enabler_read_file_bounded(guids_file, CEG_GUIDS_MAX_BYTES, &size);
    unlink(guids_file);
    bool parsed = data && ceg_guids_parse((const uint8_t *)data, size, out);
    free(data);
    if (!parsed) {
        gluon_log_warn("ceg_extract: app %u: steamservice.exe %s and wrote no usable GUIDs", game->appid,
                       exited ? "finished" : "failed");
    }
    return parsed;
}

static void hook_extract(void *job) {
    uint8_t *base = job;
    const char *exe = *(const char **)(base + g_ceg.loc.path_offset);
    uint32_t appid = *(const uint32_t *)(base + g_ceg.loc.appid_offset);
    if (exe) {
        ceg_game_set(appid, exe);
        CegGame game;
        CegGuids guids;
        if (ceg_game_get(&game) && extract_with_steamservice(&game, &guids)) {
            memcpy(base + g_ceg.loc.guid_drm_offset, guids.drm, CEG_GUID_BYTES);
            memcpy(base + g_ceg.loc.guid_split_offset, guids.split, CEG_GUID_BYTES);
            memcpy(base + g_ceg.loc.guid_merge_offset, guids.merge, CEG_GUID_BYTES);
            /* The request then carries the flags Steam gives a compatibility-tool launch on SteamOS and Linux. */
            uint32_t *flags = (uint32_t *)(base + g_ceg.loc.flags_offset);
            *flags = (*flags & ~g_ceg.anchor.native_flags) | g_ceg.anchor.compat_flags;
            gluon_log_info("ceg_extract: app %u: GUIDs extracted, Steam requests the custom executable (flags 0x%x)",
                           appid, *flags);
            return;
        }
    }
    /* Steam's own stub logs the failure and the job ends without a request, as without Gluon. */
    g_ceg.orig_extract(job);
}

static const char *not_located(const SteamclientCtx *ctx) {
    return ctx->ceg_extract.failure;
}

static bool install(const EnablerConfig *cfg, SteamclientCtx *ctx, char *detail, size_t detail_cap) {
    if (!ceg_run_init(cfg, detail, detail_cap)) return false;
    g_ceg.anchor = ctx->db->ceg_extract;
    g_ceg.loc = ctx->ceg_extract;
    uint64_t stub_vm = ctx->ceg_extract.stub_vm;
    const EnablerHookSpec specs[] = {
        {macho_image_ptr(&ctx->sc, stub_vm), (void *)hook_extract, (void **)&g_ceg.orig_extract,
         "CClientDRMDownloadJob GUID extraction"},
    };
    if (!enabler_install_hooks(specs, 1, detail, detail_cap)) return false;
    snprintf(detail, detail_cap, "GUID extraction at 0x%llx", (unsigned long long)stub_vm);
    return true;
}

const SteamclientFeature feat_ceg_extract = {"ceg_extract", NULL, not_located, install};
