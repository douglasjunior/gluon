# shellcheck shell=bash
# Shared source list for components/enabler (used by scripts/build-steam.sh and scripts/smoke.sh).

# Pure C modules tested without Dobby or dyld.
ENABLER_PURE_SOURCES=(
  "components/enabler/core/enabler_config.c"
  "components/enabler/core/enabler_io.c"
  "components/enabler/core/enabler_process.c"
  "components/enabler/core/enabler_status.c"
  "components/enabler/locator/anchor_db.c"
  "components/enabler/locator/macho_scan.c"
  "components/enabler/locator/steamclient_locate.c"
  "components/enabler/features/compat_proto.c"
  "components/enabler/features/env_filter.c"
  "components/enabler/features/terminate_policy.c"
  "components/enabler/features/webpatch_rules.c"
  "components/enabler/features/webpatch_verify.c"
)

# Runtime-only modules (dyld, Dobby hooks, logging).
ENABLER_RUNTIME_SOURCES=(
  "components/enabler/core/enabler_feature.c"
  "components/enabler/core/enabler_hooks.c"
  "components/enabler/core/enabler_init.c"
  "components/enabler/core/enabler_log.c"
  "components/enabler/features/feat_compat_enable.c"
  "components/enabler/features/feat_compat_webui.c"
  "components/enabler/features/feat_oslist_override.c"
  "components/enabler/features/feat_spawn_filter.c"
  "components/enabler/features/feat_terminate.c"
  "components/enabler/features/feat_webpatch.c"
)
