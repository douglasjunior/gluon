# Building Gluon from source

Most people should install the released `Gluon-x.y.z.dmg` (see the [README](../README.md)). This page is for developers who want to build, test or package Gluon themselves. Project conventions are in [CONTRIBUTING.md](../CONTRIBUTING.md); how the pieces fit together is in [ARCHITECTURE.md](ARCHITECTURE.md).

## Requirements

- An Apple Silicon Mac. Development and testing so far were done on macOS 27.2 (Apple M5). The app itself targets macOS 13+ (`components/app/Package.swift`, `LSMinimumSystemVersion` 13.0). GPTK 4.0 is recommended on macOS 27+, GPTK 3.0 is the stable fallback.
- Xcode Command Line Tools (`clang`, `make`, `patch`, `swift`) and **Rosetta 2** (Wine runs as x86_64 under Rosetta 2; `build.sh` checks `arch -x86_64`).
- Homebrew packages (the same set CI installs): `mingw-w64 bison flex pkg-config cmake zstd`. `meson` and `ninja` are only needed if you build optional graphics components (such as DXVK or KosmicKrisp) from source.
- The native macOS Steam client, to test through Steam.

The build scripts never install host packages: when something is missing they stop and print what is needed. Homebrew `bison`/`flex` are put first on `PATH` automatically (`/opt/homebrew/opt/...`).

## Build the runtime: `scripts/build.sh`

```bash
./scripts/build.sh                      # Wine, DXMT, enabler, lsteamclient -> dist/gluon/
./scripts/build.sh --wine=upstream      # optional: upstream Wine 11 -> dist/gluon-wine11/
./scripts/build.sh --clean              # remove the selected variant's build dir and dist first
```

Downloads are verified against the SHA-256 pins in `sbom.cdx.json` (read through `scripts/deps.sh`) and cached in `build/dl/`. Long builds log to `build/logs/`. The Wine 11 variant takes about 19 minutes; see "Wine variants" in [ARCHITECTURE.md](ARCHITECTURE.md) for how it differs (no msync, no D3DMetal).

NotProton and Dobby are git submodules (`third_party/NotProton`, `third_party/dobby`). Clone with `git clone --recurse-submodules`, or run `git submodule update --init` in an existing checkout; `scripts/build-steam.sh` links Dobby to `third_party/NotProton/vendor/dobby` where NotProton's Makefile expects it. `scripts/deps.sh check` validates the pins (needs `jq`).

## Test: `scripts/smoke.sh`

```bash
./scripts/smoke.sh                                  # PASS / FAIL / SKIP per backend
GLUON_DIST=dist/gluon-wine11 ./scripts/smoke.sh     # test the Wine 11 variant
```

Exit code 1 only when a required item fails. `PASS D3D12 via D3DMetal` appears only when GPTK is imported, otherwise `SKIP`. Tests that use the offscreen D3D9/D3D11/D3D12 samples are built from `tests/samples/` with mingw-w64 (`scripts/build-samples.sh`).

## Import Apple's Game Porting Toolkit: `scripts/import-gptk.sh`

```bash
./scripts/import-gptk.sh --open                          # opens Apple's GPTK download page
./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg
./scripts/import-gptk.sh --dist dist/gluon <dmg-or-folder>
```

D3DMetal is never redistributed or committed. The toolkit goes to `dist/gluon/lib/gptk/` (repo layout, gitignored) or, for the staged runtime inside `Gluon.app`, to `~/Library/Application Support/gluon/gptk` so the signed bundle is never modified. `GLUON_GPTK_DIR` overrides the destination; the launcher looks in `$GLUON_GPTK_DIR`, `lib/gptk` and the Application Support folder. D3DMetal only works on the default variant, not `dist/gluon-wine11`.

## Register in Steam: `scripts/install-steam.sh`

Usage: `./scripts/install-steam.sh [--runtime <dir>] [--dry-run] [--skip-gptk] [--yes] [--set-default] [--with-wine11] [--uninstall-enabler] [--uninstall-wine11]`.

```bash
./scripts/install-steam.sh --dry-run                       # preview what will change in Steam
./scripts/install-steam.sh --with-wine11 --set-default     # with Steam fully quit (Cmd+Q)
```

Run it from **your own Terminal**: macOS App Management blocks background tools from modifying `/Applications/Steam.app`.

`Steam.app` ships with the macOS Hardened Runtime, so Steam Play for Windows games is not available on an unmodified bundle. The script backs up `Info.plist`, installs the enabler (`libgluon_enabler.dylib`, adapted from NotProton), ad-hoc re-signs `Steam.app` and links the tool into `~/Library/Application Support/Steam/compatibilitytools.d/`. Everything is reversible:

```bash
./scripts/install-steam.sh --uninstall-enabler   # restore Steam.app
./scripts/install-steam.sh --uninstall-wine11    # remove only the "Gluon (Wine 11)" link
```

| Flag | Effect |
|---|---|
| `--runtime <dir>` | the runtime to register (default: the runtime the script lives in, else `$GLUON_RUNTIME`, else `dist/gluon`); `Gluon.app` passes its `Contents/Resources/runtime` |
| `--dry-run` | preview only |
| `--skip-gptk` | skip the GPTK step |
| `--yes` | do not prompt |
| `--set-default` | also edit Steam's `config.vdf` (Steam must be quit; backed up first): migrates legacy ids and makes Gluon the global Steam Play default (only for titles without a macOS build) |
| `--with-wine11` | also link `dist/gluon-wine11` as "Gluon (Wine 11)" |
| `--uninstall-enabler` | restore `Steam.app` |
| `--uninstall-wine11` | remove only the Wine 11 links |

Don't want to modify `Steam.app`? `./gluon-cli launch-steam` attempts non-modifying injection. `./gluon-cli` alone is an interactive menu (`setup`, `status`, `build`, `smoke`, `import-gptk`, `install-steam`). Full manual validation steps: [TESTING-STEAM.md](TESTING-STEAM.md).

## Build the app and the DMG

```bash
./scripts/package-app.sh --version X.Y.Z -- --swift-launcher   # -> dist/Gluon-<version>.dmg + .sha256
```

`package-app.sh [--version X.Y.Z] [--skip-build] [--compression ulmo|ulfo|udzo] [--no-verify] [-- <stage-runtime.sh flags>]` runs `build.sh` (incremental), `scripts/stage-runtime.sh` (relocatable runtime in `build/runtime-stage/runtime`), collects the legal files (including the LGPL source offer in `Contents/Resources/legal/SOURCE.txt`), runs `components/app/build-app.sh`, audits that no D3DMetal/GPTK file is included, creates the DMG and verifies it. It never touches Steam. Design and tasks: [M6-INSTALLER.md](M6-INSTALLER.md), [M6-UI-SPEC.md](M6-UI-SPEC.md).

For UI work only, build the app without a runtime:

```bash
./components/app/build-app.sh --no-runtime     # -> build/app/Gluon.app (flags: --version X.Y.Z, --sign-outer-only)
```

`build-app.sh` generates `en.lproj` from the keys of `components/app/Resources/pt-BR.lproj/Localizable.strings` and renders the icon.

## Swift packages and tests

- `components/app` (`Gluon.app`: `GluonCore` action layer + SwiftUI UI): `cd components/app && swift test`
- `components/launcher` (`GluonKit` library, `gluon` launcher and `steam-compat-map` executables): `cd components/launcher && swift test`
- **Launcher parity test:** two launchers exist, the Python reference `launcher/gluon` (used by the dev `dist/gluon` from `build.sh`) and the Swift one in `components/launcher` (shipped in the app). `./tests/launcher-parity.sh` runs both in `GLUON_DRY_RUN=1` mode over a matrix and diffs environment, command line, cwd and prefix actions. It must stay green; set `GLUON_SWIFT_BIN=<path>` to skip the Swift build, `--keep` to keep the temp tree.

## Benchmarks

`./scripts/bench.sh <captain-spirit|little-nightmares|guacamelee|witcher3|appid:relative/exe> [tag]` launches a game exactly like Steam does and records FPS, CPU and memory to `build/bench/results.tsv`. Method, A/B tables and rejected ideas: [PERFORMANCE.md](PERFORMANCE.md). The display must be awake while it samples.

## CI and releases

- `.github/workflows/ci.yml` (push to `main` and pull requests, `macos-15`): repo lint (no `d3dmetal`/`crossover` paths in git, `bash -n` on scripts, `py_compile` of the Python launcher, `plutil -lint` of the pt-BR strings), Swift launcher tests, the parity test, `Gluon.app` tests and a UI-only app build with `codesign --verify`.
- `.github/workflows/release.yml`: **to cut a release, publish a GitHub Release with a semver tag** (for example `v0.2.0`) and release notes. The workflow derives the version from the tag, obtains the prebuilt runtime (see below), builds the DMG with `package-app.sh --version <version> --skip-build -- --swift-launcher` and uploads `Gluon-<version>.dmg` and `.sha256` to that Release. It can also be started by hand (`workflow_dispatch`, with a version input), in which case the DMG is a workflow artifact.

- **Prebuilt runtime.** The slow part (Wine and friends, `dist/gluon`) is a content-addressed GitHub pre-release `runtime-<hash12>`, where the hash is `scripts/runtime-hash.sh`. `release.yml` reuses it when the runtime inputs did not change (an app-only release takes minutes) and builds and publishes it first otherwise (about 45 minutes). `runtime.yml` also publishes it on pushes to `main` that touch runtime inputs, so the next release is usually fast. Local work is unchanged (`./scripts/build.sh`). To try the fast path locally: `scripts/runtime-artifact.sh pack <dir>`, then `scripts/runtime-artifact.sh fetch <hash> <dir>/gluon --from-dir <dir>` and `package-app.sh --skip-build -- --swift-launcher --src <dir>/gluon`. Details and how to force a rebuild: [BUILD-PIPELINE.md](BUILD-PIPELINE.md).

## Logs

- Build logs: `build/logs/`.
- Game runs: `~/Library/Application Support/gluon/last-run.log` (override with `GLUON_LOG_FILE`; see [CONFIGURATION.md](CONFIGURATION.md)).
- Setup app: `~/Library/Logs/Gluon/setup.log`.
- Benchmarks: `build/bench/`.

## Testing the app's first launch

A DMG downloaded in a browser is quarantined and Gatekeeper rejects the ad-hoc signed app until the user chooses Open Anyway. For repeat tests without the dialog: `xattr -dr com.apple.quarantine /Applications/Gluon.app`.
