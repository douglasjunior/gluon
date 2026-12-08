# 0034 — Steam integration updates and historical ADR amendments

- Status: Superseded by [0035](0035-steam-build-data-and-repository-checks.md)
- Date: 2026-12-07

## Context and Problem Statement

Several implementation details changed after ADRs `0021`, `0026`, `0028`, and `0029` were accepted, while accepted ADRs
must not be rewritten. This ADR records the current behavior and amends those ADRs cleanly.

## Considered Options

- Leave historical ADRs unamended and contradict them in `docs/`.
- Record the material changes in a new ADR and mark the earlier ADRs `Amended by 0034`.

## Decision Outcome

Chosen option: "Record the material changes in a new ADR and mark the earlier ADRs `Amended by 0034`":

1. **Runtime hash inputs (amends [ADR 0021](0021-content-addressed-prebuilt-runtime.md)):** `scripts/runtime-hash.sh`
   `INPUT_PATHS` is the single source of truth for runtime inputs (including `patches/lsteamclient`,
   `components/shared`, and `scripts/lib/enabler-sources.sh`), enforced against `.github/workflows/runtime.yml` by
   `scripts/lint.sh`.
2. **lsteamclient patch series (amends [ADR 0026](0026-own-lsteamclient-patches.md)):** `patches/lsteamclient/` now
   contains 9 single-purpose patches after splitting `0004` into `0004-macos-overlay-loader.patch` and
   `0005-macos-overlay-callback-forward.patch` (renumbering `0005`–`0008` to `0006`–`0009`).
3. **Enabler status file and unvalidated builds (amends [ADR 0028](0028-own-enabler.md)):**
   - `steam-status.jsonl` appends across Steam starts and truncates only when its size reaches 64 KiB, preserving
     `lsteamclient` `missing_interface` records across restarts.
   - Built-in structural anchor defaults (`anchor_db_init_defaults`) and embedded `webpatch` defaults were removed. On
     an unvalidated Steam build, both `steamclient.dylib` hooks and `webpatch` refuse to install (`"failed"` /
     `"unvalidated steam build"`); only `spawn_filter` runs.
4. **App compatibility fallback and WebUI constants (amends [ADR 0029](0029-steam-integration-hardening-and-guardrails.md)):**
   - `SteamCompatibility.fallbackValidatedSteamBuild` was removed; the validated Steam build is derived solely from
     shipped `*.json` anchors.
   - Non-per-build implementation constants in `feat_compat_webui.c` remain local, while all per-build Steam data
     lives in `components/enabler/anchors/<build>.json`.
5. **Historical symbol renames (notes on [ADR 0022](0022-setup-steps-native-in-swift.md), [ADR 0024](0024-layered-source-layout.md)):**
   - In `GluonCore`, `copySignatures` was renamed to `copyAnchors` and `SetupCLI.swift` moved to `CLI/SetupCLI.swift`.
   - In `GluonKit`, `FS` was renamed to `FileSystem`.

### Consequences

- Good: accepted ADRs remain immutable historical records while every current doc and ADR index reflects reality.
- Bad: readers following older ADRs must follow their `Amended by 0034` link.

## More Information

Amends [0021](0021-content-addressed-prebuilt-runtime.md), [0026](0026-own-lsteamclient-patches.md),
[0028](0028-own-enabler.md), and [0029](0029-steam-integration-hardening-and-guardrails.md).
