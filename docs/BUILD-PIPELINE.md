# Build pipeline: pinned dependencies, versioned runtime, fast releases

Status: plan approved by the user on 2026-11-30. Phase 1 (submodules + SBOM, replacing `deps.lock`) is **done**; phase 2 (versioned runtime release) is pending.

## Problem
- A release takes ~46 min on GitHub Actions; ~43 min of it is compiling Wine and the Windows-side
  components. The Swift app itself builds in ~1 min. An app-only release rebuilds everything.
- `deps.lock` is an ad-hoc `|`-separated text file parsed with `awk`. It cannot be validated, and it is
  not the source of truth: URLs and sha256 pins are duplicated by hand in `build.sh`,
  `build-gnutls.sh`, `stage-graphics.sh`, `stage-runtime.sh` ("mirrored in deps.lock").

## Decision: use existing standards, not a custom format
| Concern | Standard used |
|---|---|
| Git dependencies (NotProton, Dobby, ...) | **git submodules** pinned by commit (git verifies them) |
| Downloaded archives (Wine CX tarball, GnuTLS, nettle, DXMT/DXVK/vkd3d-proton releases, ...) | **CycloneDX 1.6 SBOM** `sbom.cdx.json`: name, version, download URL, SHA-256, license per component |
| Validation in CI | official **CycloneDX CLI** (`cyclonedx validate`) + `scripts/deps.sh check` (every archive has a URL and a SHA-256, every submodule is initialised at its pinned commit) |
| Version updates | **Dependabot** (`gitsubmodule` and `github-actions` ecosystems) |
| Reading pins in scripts | `jq` over the SBOM via `scripts/deps.sh` (no pin is written anywhere else) |
| Compiled runtime | **content-addressed runtime release** (the Whisky "Wine Libraries" model, see below) |

Why not SwiftPM/Xcode for the C side: Wine uses autotools and cross-compiles Windows PE DLLs with
MinGW; no Apple build tool covers that. Apps in the same space (Whisky, Kegworks, Gcenx builds) build
the Wine engine separately and ship it as a versioned artifact with a checksum.

## Versioned runtime
- The runtime (`dist/gluon/`: Wine CX + DXMT + lsteamclient + enabler + overlay + GnuTLS + launcher
  manifests) is identified by an **input hash**: SHA-256 over the SBOM components it uses, the
  submodule commits, `patches/`, the runtime parts of `components/`, and the build scripts.
- It is published as a GitHub **pre-release** tagged `runtime-<short hash>` (never "latest"), with
  `gluon-runtime-<hash>.tar.zst`, its `.sha256`, and a CycloneDX SBOM describing what is inside.
- `.github/workflows/runtime.yml` builds and publishes it when runtime inputs change on `main`
  (and on demand). `release.yml` computes the same hash: if the runtime release exists it downloads
  and verifies it (minutes); if not, it builds it and publishes it first.
- GitHub Releases are used instead of `actions/cache` because caches are evicted after 7 days
  without use, and releases are rarer than that.
- Local development is unchanged: `./scripts/build.sh` still builds everything from source.

## Phase 1 (done): submodules + SBOM
- `deps.lock` is gone. Git dependencies are submodules: `third_party/NotProton` and `third_party/dobby`
  (Dobby cannot nest inside NotProton's submodule, so `scripts/build-steam.sh` links it at
  `third_party/NotProton/vendor/dobby`; NotProton has `ignore = untracked` in `.gitmodules`).
- Archives (Wine CX/upstream, DXMT, DXVK, vkd3d-proton, nettle, GnuTLS, python-build-standalone) are in
  `sbom.cdx.json` (CycloneDX 1.6). Submodule deps are listed there too for licensing; `scripts/deps.sh check`
  fails if their version differs from the submodule gitlink.
- Every script reads pins through `scripts/deps.sh` (`get`, `fetch`, `check`, `hash`).
- CI validates the SBOM with the CycloneDX CLI and runs `scripts/deps.sh check`; Dependabot tracks submodules and
  GitHub Actions.
- Removed as unused: `dxmt-source` (the build uses the DXMT release archive), `kosmickrisp` (not built or staged by any
  script), `notproton-lsc` (pinned by NotProton's own `lsteamclient/fetch.sh`).
