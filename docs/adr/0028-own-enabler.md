# 0028 — Own enabler (`components/enabler`)

- Status: Amended by [0035](0035-steam-build-data-and-repository-checks.md),
  [0036](0036-no-migration-from-pre-release-installs.md), [0055](0055-run-steams-ceg-steps-like-steam-for-linux.md),
  [0058](0058-steam-build-identified-by-steamclient-uuid.md) and
  [0075](0075-try-the-newest-tested-steam-build-on-any-steam.md)
- Date: 2026-12-06

## Context and Problem Statement

Gluon previously built `libgluon_enabler.dylib` from an external submodule using its Makefile and Python code generator,
and shipped that project's signature database in its own folder under `~/Library/Application Support/`
([ADR 0008](0008-steam-integration-via-external-enabler-and-lsteamclient.md)). Most of that enabler served features
Gluon does not use, while Steam updates could silently break hooks without surfacing any diagnostic in `Gluon.app`. Per
[ADR 0025](0025-own-steam-integration.md) and [STEAM-INTEGRATION-PLAN.md](https://github.com/douglasjunior/gluon/blob/5dff7fb2ff825482e1743feadd8a8bab15d7ebf1/docs/STEAM-INTEGRATION-PLAN.md), phase 3
replaces that dylib with Gluon's own layered C implementation in `components/enabler`, scoped strictly to the six
features measured in phase 0 ([steam-client.md](../../.agents/skills/steam-enabler/references/steam-client.md)).

## Considered Options

- **Option 1: Layered C enabler (`components/enabler`) with structural anchors, JSON anchor DB, and JSONL status.**
  Build `libgluon_enabler.dylib` (arm64) directly with Dobby from `third_party/dobby` in `scripts/build-steam.sh`,
  resolve hooks from structural anchors (strings, ADRP+ADD xrefs, instruction decoding, call relations) stored in
  Gluon's own JSON anchor database, degrade each feature independently, and write per-feature status to
  `steam-status.jsonl`.
- **Option 2: Static byte-pattern signatures only.** Match raw instruction byte sequences per Steam build without
  structural decoding or a status file.

## Decision Outcome

Chosen option: "Option 1: Layered C enabler with structural anchors, JSON anchor DB, and JSONL status".

1. **Injection points and process scoping:**
   - `steam_osx` loads `libgluon_enabler.dylib` via `DYLD_INSERT_LIBRARIES` (either installed in `Steam.app`
     `Info.plist` `LSEnvironment` or injected in try-out mode). It installs `spawn_filter` immediately and waits for
     `steamclient.dylib` via `_dyld_register_func_for_add_image` to install `compat_enable`, `oslist_override`,
     `compat_webui`, and `terminate_fallback`.
   - The main `Steam Helper` process (no `--type=` flag) installs `spawn_filter` and `webpatch` (in-memory `steamui`
     JS patching on read-only opens).
   - Typed CEF subprocesses (`--type=...`) and unrelated binaries are immediate no-ops.
2. **Structural anchor resolution & Gluon anchor database:**
   - Functions and struct offsets are located from immutable string anchors, ARM64 `ADRP+ADD` xrefs,
     `CCompatManager::Validate` field-offset decoding, and `BL`/`B` call-graph edges rather than brittle raw byte patterns.
   - Gluon ships its own JSON anchor database (`components/enabler/anchors/<build>.json`), installed into
     `~/Library/Application Support/gluon/anchors/` (honouring `GLUON_APP_SUPPORT`). When a Steam build has no matching
     file, the locator falls back to built-in structural anchors and reports per-feature results.
3. **Per-feature degradation & status reporting:**
   - Each of the six features (`compat_enable`, `oslist_override`, `compat_webui`, `webpatch`, `spawn_filter`,
     `terminate_fallback`) initializes independently. A miss disables only that feature.
   - **Unvalidated Steam build policy:** when `<anchors_dir>/<steam_build>.json` is missing or fails validation,
     POSIX/anchor-guarded features (`spawn_filter`, `webpatch`) still run, while all four `steamclient.dylib` binary
     hooking features (`compat_enable`, `oslist_override`, `compat_webui`, `terminate_fallback`) refuse to hook and
     report `"failed"` with `"detail":"unvalidated steam build"`.
   - Each Steam start truncates `GLUON_STEAM_STATUS_FILE` (`$GLUON_APP_SUPPORT/steam-status.jsonl`) on the main
     `steam_osx` session start and appends one JSON line per feature, read by `GluonCore` so `Gluon.app` Home surfaces
     one "Steam compatibility" notice showing what broke, for which game, and the installed vs validated Steam build
     (`1794536281`).
4. **Pure logic separation:**
   - ARM64 buffer scanning (`macho_scan.c`), JSON anchor parsing (`anchor_db.c`), CompatManager protobuf encoding
     (`compat_proto.c`), JS patching (`webpatch_rules.c`), `envp` filtering (`env_filter.c`), and JSON escaping
     (`enabler_status.c`) are pure C functions tested in `scripts/smoke.sh` without Steam or Dobby.

### Consequences

- Good: Gluon owns all enabler code (~1,500 lines of focused C, no Python, no code generators), and Steam updates that
  break a single feature degrade cleanly and are visible in `Gluon.app`.
- Good: `SteamSetup` migrates away from that older signature folder while removing only the exact legacy signature files
  Gluon itself previously copied.
- Bad: `components/enabler` is arm64-only (matching Apple Silicon hosts) and relies on Steam's internal C++ layout for
  `CCompatManager` and `CWebUIJobDispatcher`.

## More Information

- [steam-client.md](../../.agents/skills/steam-enabler/references/steam-client.md), [STEAM-INTEGRATION-PLAN.md](https://github.com/douglasjunior/gluon/blob/5dff7fb2ff825482e1743feadd8a8bab15d7ebf1/docs/STEAM-INTEGRATION-PLAN.md).
- [ADR 0008](0008-steam-integration-via-external-enabler-and-lsteamclient.md) remains Accepted until phase 4 removes the
  external submodule.
