# 0026 — Own lsteamclient patch series and SBOM pin

- Status: Accepted
- Date: 2026-12-06

## Context and Problem Statement

Gluon previously assembled `dlls/lsteamclient/` by parsing `third_party/NotProton/lsteamclient/fetch.sh` and
overlaying NotProton's modified source files and `serialized005.patch`
([ADR 0008](0008-steam-integration-via-notproton-enabler-and-lsteamclient.md)).
That coupled Gluon's Wine build to the internal layout of `third_party/NotProton` and meant Gluon did not own the
patches applied to Proton's `lsteamclient` tree.

## Considered Options

- Keep parsing `third_party/NotProton/lsteamclient/fetch.sh` and copying its replacement files.
- Pin Proton's `lsteamclient` source tarball in `sbom.cdx.json` and maintain Gluon's own patch series under
  `patches/lsteamclient/`, authored from the phase 0 behavior specification
  ([STEAM-INTEGRATION-SPEC.md](../STEAM-INTEGRATION-SPEC.md)).

## Decision Outcome

Chosen option: "Pin in `sbom.cdx.json` and maintain Gluon's own patch series", following
[ADR 0025](0025-own-steam-integration.md) and [ADR 0020](0020-pin-dependencies-with-submodules-and-sbom.md).

Proton's `lsteamclient` source (commit `164e0ccd2ea2b1ec2e5d08dc97f65b184c2539ca`) is pinned as an archive
component (`proton-lsteamclient`) in `sbom.cdx.json`, fetched and SHA-256 verified through `scripts/deps.sh`.
`scripts/prepare-lsteamclient.sh` caches the extracted tree by commit under `build/lsteamclient-src/<commit>/`
and applies eight single-purpose patches under `patches/lsteamclient/`:

1. `0001-macos-steamclient64-lookup-and-vtable.patch`
2. `0002-macos-optional-interface-checks.patch`
3. `0003-macos-steam-input-keycode-stub.patch`
4. `0004-macos-overlay-loader-and-callback.patch`
5. `0005-macos-nominmax-build-fix.patch`
6. `0006-macos-path-conversion-safety.patch`
7. `0007-macos-serialized005.patch`
8. `0008-macos-report-missing-interface.patch`

To land phase 1 cleanly before phase 2 (`components/overlay-shim`) replaces the overlay shim and flips the
launcher variables, patch `0004` checks `GLUON_OVERLAY_SHIM` / `gluon_overlay_shim_*` first and falls back to
`NOTPROTON_OVERLAY_SHIM` / `np_overlay_shim_*`. That fallback and the launcher rename are completed in phase 2.

### Consequences

- Good: `scripts/prepare-lsteamclient.sh` and `scripts/build-steam.sh` no longer depend on
  `third_party/NotProton` for `lsteamclient`.
- Good: every macOS change to `lsteamclient` is an explicit, documented patch in `patches/lsteamclient/`.
- Bad: until phase 2 lands, `lsteamclient` carries a small fallback lookup for the legacy overlay shim names.

## More Information

[STEAM-INTEGRATION-SPEC.md](../STEAM-INTEGRATION-SPEC.md), [STEAM-INTEGRATION-PLAN.md](../STEAM-INTEGRATION-PLAN.md).
[ADR 0008](0008-steam-integration-via-notproton-enabler-and-lsteamclient.md) remains Accepted until phases 2 and 3
also land.
