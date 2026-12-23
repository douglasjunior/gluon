# 0026 — Own lsteamclient patch series and SBOM pin

- Status: Amended by [0035](0035-steam-build-data-and-repository-checks.md), [0040](0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md), [0051](0051-load-the-overlay-in-the-game-process.md)
- Date: 2026-12-06

## Context and Problem Statement

Gluon previously assembled `dlls/lsteamclient/` by parsing a fetch script of an external submodule and overlaying that
project's modified source files and patch ([ADR 0008](0008-steam-integration-via-external-enabler-and-lsteamclient.md)).
That coupled Gluon's Wine build to the internal layout of that submodule and meant Gluon did not own the patches applied
to Proton's `lsteamclient` tree.

## Considered Options

- Keep parsing the submodule's fetch script and copying its replacement files.
- Pin Proton's `lsteamclient` source tarball in `sbom.cdx.json` and maintain Gluon's own patch series under
  `patches/lsteamclient/`, authored from the phase 0 behavior specification
  ([steam-client.md](../../.agents/skills/steam-enabler/references/steam-client.md)).

## Decision Outcome

Chosen option: "Pin in `sbom.cdx.json` and maintain Gluon's own patch series", following
[ADR 0025](0025-own-steam-integration.md) and [ADR 0020](0020-pin-dependencies-with-submodules-and-sbom.md).

Proton's `lsteamclient` source (commit `164e0ccd2ea2b1ec2e5d08dc97f65b184c2539ca`) is pinned as an archive component
(`proton-lsteamclient`) in `sbom.cdx.json`, fetched and SHA-256 verified through `scripts/deps.sh`.
`scripts/prepare-lsteamclient.sh` caches the extracted tree by commit under `build/lsteamclient-src/<commit>/` and
applies eight single-purpose patches under `patches/lsteamclient/`:

1. `0001-macos-steamclient64-lookup-and-vtable.patch`
2. `0002-macos-optional-interface-checks.patch`
3. `0003-macos-steam-input-keycode-stub.patch`
4. `0004-macos-overlay-loader-and-callback.patch`
5. `0005-macos-nominmax-build-fix.patch`
6. `0006-macos-path-conversion-safety.patch`
7. `0007-macos-serialized005.patch`
8. `0008-macos-report-missing-interface.patch`

Patch `0004` loads `GLUON_OVERLAY_SHIM` and forwards `GameOverlayActivated_t` callbacks to `gluon_overlay_shim_*`
([ADR 0027](0027-own-overlay-shim.md)).

### Consequences

- Good: `scripts/prepare-lsteamclient.sh` and `scripts/build-steam.sh` no longer depend on the external submodule for
  `lsteamclient`.
- Good: every macOS change to `lsteamclient` is an explicit, documented patch in `patches/lsteamclient/`.

## More Information

[steam-client.md](../../.agents/skills/steam-enabler/references/steam-client.md), [STEAM-INTEGRATION-PLAN.md](https://github.com/douglasjunior/gluon/blob/5dff7fb2ff825482e1743feadd8a8bab15d7ebf1/docs/STEAM-INTEGRATION-PLAN.md).
[ADR 0008](0008-steam-integration-via-external-enabler-and-lsteamclient.md) remains Accepted until phases 2 and 3 also
land.
