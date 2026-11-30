# Build pipeline: pinned dependencies, versioned runtime, fast releases

Status: plan approved by the user on 2026-11-30. Phase 1 (submodules + SBOM, replacing `deps.lock`) is **done**; phase 2 (content-addressed runtime release) is **done** (implemented; first end-to-end run on GitHub Actions pending).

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
- Archives (Wine CX/upstream, DXMT, DXVK, vkd3d-proton, nettle, GnuTLS) are in
  `sbom.cdx.json` (CycloneDX 1.6). Submodule deps are listed there too for licensing; `scripts/deps.sh check`
  fails if their version differs from the submodule gitlink.
- Every script reads pins through `scripts/deps.sh` (`get`, `fetch`, `check`, `hash`).
- CI validates the SBOM with the CycloneDX CLI and runs `scripts/deps.sh check`; Dependabot tracks submodules and
  GitHub Actions.
- Removed as unused: `dxmt-source` (the build uses the DXMT release archive), `kosmickrisp` (not built or staged by any
  script), `notproton-lsc` (pinned by NotProton's own `lsteamclient/fetch.sh`).

## Phase 2 (done): content-addressed runtime
### How it works
- **Boundary.** The artifact is `dist/gluon` as left by `./scripts/build.sh` (Wine CX, DXMT/DXVK/vkd3d-proton, GnuTLS, enabler,
  overlay, lsteamclient, manifests; the Swift launcher is deliberately not part of it), unstripped and **not** relocated. Everything after it is cheap and stays in
  the app release: `stage-runtime.sh` (relocation to `@rpath`/`@loader_path`, stripping, building and embedding the Swift launcher from source, which overwrites any launcher in the fetched tree) and
  `build-app.sh`. `stage-runtime.sh` only reads `--src` and is path independent (it rewrites every absolute Mach-O install name
  and fails if a dependency cannot be resolved next to the file), so a tarball built on another machine stages the same way;
  this was verified by staging a copy extracted under a different path.
- **Never in the artifact:** the user's GPTK (`lib/gptk`) and anything named `d3dmetal` / `libd3dshared`; `pack` excludes them
  and fails if one slips in.
- **Hash.** `scripts/runtime-hash.sh` = sha256 over: `scripts/deps.sh hash` of the SBOM components the cx build uses
  (wine-cx, dxmt, dxvk, vkd3d-proton, nettle, gnutls, notproton, dobby; **not** wine-upstream), the content of the git-tracked build scripts (`build*.sh`, `stage-graphics.sh`,
  `prepare-lsteamclient.sh`, `deps.sh`, `runtime-hash.sh`), `patches/wine-cx`, `components/{overlay-glfix,lsteamclient-compat,steam-shim}`,
  `manifests/`, the submodule gitlinks, and `RUNTIME_FORMAT`. Paths are sorted (`LC_ALL=C`), content is hashed,
  mtimes are ignored. `components/app`, `components/launcher` (the Swift launcher: `pack` leaves `gluon/gluon` and `gluon/scripts` out, `build.sh` and `stage-runtime.sh` rebuild it), tests, docs, workflows, `stage-runtime.sh` and
  `package-app.sh` are deliberately not inputs: changing them reuses the runtime.
- **Release.** `scripts/runtime-artifact.sh` (`pack`, `fetch`, `exists`, `publish`, `ensure`) stores it as a GitHub **pre-release**
  `runtime-<hash12>` (never latest) with `gluon-runtime-<hash>.tar.zst`, `.sha256` and a CycloneDX SBOM of the contents (components +
  input hash). The release is created as a draft and published after the upload, so a half-uploaded runtime is never seen.
- **Workflows.** `.github/workflows/runtime.yml` (push to `main` touching runtime inputs, manual, and `workflow_call`): job `plan`
  computes the hash and checks for the release; job `build` (only when missing; Rosetta, mingw-w64 etc.; concurrency group
  `runtime-<hash12>`) runs `runtime-artifact.sh ensure --no-fetch` (build.sh, pack, publish). `release.yml` calls it, then its
  `release` job installs only `zstd` and `mingw-w64` (PE `strip`), runs the Swift tests, fetches the runtime into `dist/gluon`
  and runs `package-app.sh --skip-build`. An app-only release therefore takes minutes.
- `package-app.sh --skip-build` now skips only `build.sh` (it still stages `dist/gluon` and honours stage flags, including
  `--src`); the old "reuse the stage as it is" behaviour is `--reuse-stage`.

### Operating it
- **Release the app:** publish a GitHub Release with a semver tag (see [BUILDING.md](BUILDING.md)). If `runtime-<hash12>` exists the run
  fetches it; otherwise it builds and publishes it first (about 45 minutes, once per hash).
- **Force a runtime rebuild** without changing any input (new runner image, toolchain change, suspicious artifact): bump
  `RUNTIME_FORMAT` in `scripts/runtime-hash.sh` and push. Old `runtime-*` releases can be deleted by hand at any time; the next run
  rebuilds what it needs.
- **Check locally:** `scripts/runtime-hash.sh` (add `--list` to see the hashed manifest), `scripts/runtime-artifact.sh exists`.
  `pack <dir>` and `fetch <hash> <dir> --from-dir <packdir>` work offline for testing.
- **Dependabot submodule bumps** change the gitlink but not the SBOM: run `scripts/deps.sh sync` and commit (CI's
  `deps.sh check` says so). That changes the hash, so the merge to `main` builds a new runtime.
- Caveat: tags `runtime-*` are created by the workflow with `GITHUB_TOKEN`, which does not trigger other workflows; `release.yml`
  also ignores `published` events whose tag starts with `runtime-`.
