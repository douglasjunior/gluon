# Building Gluon from source

Most people should install the released `Gluon-x.y.z.dmg` (see the [README](../README.md)). This page is for developers
who want to build, test or package Gluon themselves. Project conventions are in [CONTRIBUTING.md](../CONTRIBUTING.md);
how the pieces fit together is in [ARCHITECTURE.md](ARCHITECTURE.md).

## Requirements

- An Apple Silicon Mac. Development and testing so far were done on macOS 27.2 (Apple M5). Gluon targets macOS
  15+ (`MIN_MACOS` in `components/native.mk`, DXMT's floor). GPTK 4.0 is recommended on macOS 27+, GPTK 3.0 is
  the stable fallback.
- Xcode Command Line Tools (`clang`, `make`, `patch`, `swift`) and **Rosetta 2** (Wine runs as x86_64 under Rosetta 2;
  `build.sh` checks `arch -x86_64`).
- Homebrew packages: `mingw-w64 bison flex pkgconf cmake zstd meson ninja nasm`. CI checks that MinGW, which shapes the
  shipped DLLs, is the version pinned in `scripts/check-build-tools.sh`; run it to compare yours. `meson`, `ninja` and
  `nasm` build GStreamer and FFmpeg (below) and the optional graphics components (such as DXVK or KosmicKrisp).
- The native macOS Steam client, to test through Steam.

The build scripts never install host packages: when something is missing they stop and print what is needed. Homebrew
`bison`/`flex` are put first on `PATH` automatically (`/opt/homebrew/opt/...`).

## Build the runtime: `scripts/build.sh`

```bash
./scripts/build.sh                      # Wine, Wine Mono and Gecko, DXMT, enabler, lsteamclient -> dist/gluon/
./scripts/build.sh --wine=upstream      # optional: upstream Wine 11 -> dist/gluon-wine11/
./scripts/build.sh --clean              # remove the selected variant's build dir and dist first
```

Downloads are verified against the SHA-256 pins in `sbom.cdx.json` (read through `scripts/deps.sh`) and cached in
`build/dl/`. Long builds log to `build/logs/`. The Wine 11 variant takes about 19 minutes; see "Wine variants" in
[ARCHITECTURE.md](ARCHITECTURE.md) for how it differs (no msync, no D3DMetal).

`scripts/build-wine-libs.sh` (run by `build.sh`) builds the x86_64 libraries Wine loads at run time: GnuTLS with nettle
for schannel and FreeType for fonts. They go to `build/wine-libs-x86_64`, are cached under a stamp of their pins and
build flags, and are staged in `dist/gluon/lib`, where the launcher's `DYLD_FALLBACK_LIBRARY_PATH` lets Wine's `dlopen`
find them. `build.sh` configures Wine against that prefix with `--with-freetype`, so a Wine built without FreeType is
an error, and its stamp includes the libraries and the configure arguments. `make install` puts Wine's fonts in
`dist/gluon/share/wine/fonts`, which Wine loads directly; the fonts installed on the Mac are listed by CoreText
(`load_mac_fonts` in `dlls/win32u/freetype.c`) and read through FreeType
([ADR 0038](adr/0038-ship-freetype-and-wine-fonts.md)).

`scripts/build-gstreamer.sh` (also run by `build.sh`, after the script above) builds the media backend of Wine's
`winegstreamer`: GLib, GStreamer with the plugins listed in the script, and an LGPL FFmpeg with the decoders games need
plus gst-libav, all for x86_64 from pinned archives with meson, ninja and nasm. They go to `build/gstreamer-x86_64`
under a stamp of the pins and the script, and are staged in `dist/gluon/lib` (libraries) and
`dist/gluon/lib/gstreamer-1.0` (plugins) with `@rpath` install names and `@loader_path` rpaths, which the script checks.
Wine is configured `--with-gstreamer`, so a missing GStreamer is a configure error, and its stamp includes this prefix.
The launcher points GStreamer at the staged plugins only ([ADR 0046](adr/0046-ship-gstreamer-media-backend.md),
[CONFIGURATION.md](CONFIGURATION.md)). Compiling GStreamer and FFmpeg adds a few minutes to the first build. To change a
decoder or plugin, edit its list at the top of the script. `tests/samples/media/generate.sh` rebuilds the two clips
`smoke.sh` decodes.

`third_party/dobby` is a git submodule used by `components/enabler` (`scripts/build-steam.sh` builds `dobby_static` for
`arm64` directly with CMake). Clone with `git clone --recurse-submodules`, or run `git submodule update --init` in an
existing checkout. `scripts/deps.sh check` validates the pins (needs `jq`).

### Worktrees and the compiler cache

A new git worktree does not rebuild what another worktree of the same repository has already built with the same
inputs ([ADR 0052](adr/0052-reuse-builds-across-worktrees.md)). Before a cached step builds, it looks in the other
worktrees (`git worktree list`, the main checkout first) for a result whose `.gluon-stamp` equals the stamp it would
write, and copies it with APFS clones (`cp -c`: no space used until a file changes, and modification times kept, so
`make` sees the copy as up to date). The other worktree is only read, and a copy is this worktree's own.

| Reused | Matched by |
| --- | --- |
| `build/dl/<archive>` | the SHA-256 pin in `sbom.cdx.json` (`scripts/deps.sh fetch`) |
| `build/wine-libs-x86_64`, `build/gstreamer-x86_64` | `prefix_inputs_stamp` in `scripts/lib/build-prefix.sh` |
| `third_party/wine-cx` with `build/wine-cx`, both or neither (`third_party/wine` and `build/wine-upstream` for `--wine=upstream`) | `wine_stamp` in `scripts/build.sh`, written in the build tree once `make` has finished |
| `build/dobby-arm64` | the Dobby commit and CMake arguments (`build_dobby` in `scripts/build-steam.sh`) |

What a component's Makefile builds (`build/enabler`, `build/lsteamclient-unix-*`, ...) is not reused: its dependency
files hold absolute paths. It builds in seconds or goes through the compiler cache.

A cached step can be reused only if its stamp records every input (CONTRIBUTING.md, "Cached build steps record their
inputs") and nothing a consumer reads from its output names the checkout:

- Wine is configured through a relative path to its source, finds the prefixes through relative `pkg-config` paths
  and has a placeholder prefix; it installs with `make install prefix=dist/gluon`. `build.sh` stops if the Makefile
  names the checkout. The debug information of the Windows DLLs still records the directory they were compiled in,
  which is harmless.
- The prefixes' `.pc` files name their location as `${pcfiledir}/../..`, and the GnuTLS libraries are relinked by
  name when they are staged.
- Dobby's CMake files name the checkout, but only `libdobby.a` is used.

A new cached step that should be reused calls `reuse_from_worktree` (`scripts/lib/common.sh`) after its own stamp check,
and writes its stamp only once nothing writes into its output any more. The Wine trees are written by several steps
(`make`, `make install`, the lsteamclient steps of `build-steam.sh`), so `build.sh` removes their stamp when it starts
and writes it back after the last of them: a worktree that is building is never copied from.

The compiler cache is [ccache](https://ccache.dev) (`brew install ccache`), used when it is installed: `build.sh` puts
`build/ccache-bin` first on `PATH`, with a link to ccache for each installed compiler the builds call by name (`clang`,
`cc`, the MinGW `gcc` and `g++`), so Wine, the prefixes and the components compile through it without naming it. Its
cache is ccache's own, outside the repository and shared by every checkout (`ccache -s` shows where and how full);
paths under the repository root are hashed relative to it, so worktrees share hits.

| Variable | Effect |
| --- | --- |
| `GLUON_REUSE_WORKTREES=0` | build everything in this worktree, copying nothing from the others |
| `GLUON_CCACHE=0` | compile without ccache even when it is installed |

To build a step in this worktree instead of taking it again, delete its directory (`./scripts/build.sh --clean`
deletes the Wine build) and build with `GLUON_REUSE_WORKTREES=0`. Deleting a copy never touches the worktree it came
from. `ccache -C` empties the compiler cache.

## Test: `scripts/smoke.sh`

```bash
./scripts/smoke.sh                                  # PASS / FAIL / SKIP per backend
GLUON_DIST=dist/gluon-wine11 ./scripts/smoke.sh     # test the Wine 11 variant
```

Exit code 1 only when a required item fails. `PASS D3D12 via D3DMetal` appears only when GPTK is imported, otherwise
`SKIP`. The items that run a program (the offscreen D3D9/D3D11/D3D12 samples, the text metrics sample, the media
sample that decodes MPEG-1 and WMV clips through GStreamer, an HTML document through Wine Gecko in 32-bit and 64-bit
form) use samples built from `tests/samples/` with mingw-w64 (`scripts/build-samples.sh`); the Wine Mono item compiles
its own C# sample with Wine Mono's compiler.

## Import Apple's Game Porting Toolkit: `scripts/import-gptk.sh`

```bash
./scripts/import-gptk.sh --open                          # opens Apple's GPTK download page
./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg
./scripts/import-gptk.sh --dist dist/gluon <dmg-or-folder>
```

D3DMetal is never redistributed or committed. The toolkit goes to `dist/gluon/lib/gptk/` (repo layout, gitignored) or,
for the staged runtime inside `Gluon.app`, to `~/Library/Application Support/gluon/gptk` so the signed bundle is never
modified. `GLUON_GPTK_DIR` overrides the destination; the launcher looks in `$GLUON_GPTK_DIR`, `lib/gptk` and the
Application Support folder. D3DMetal only works on the default variant, not `dist/gluon-wine11`.

## Fetch Valve's legacycompat files: `scripts/fetch-legacycompat.sh`

```bash
./scripts/fetch-legacycompat.sh --dry-run    # says what it would download
./scripts/fetch-legacycompat.sh              # downloads, verifies and stores Steam.dll and steamclient*.dll
```

Games with Steam DRM (BioShock, Mirror's Edge) load Valve's `Steam.dll` and open Valve's `steamclient.dll` or
`steamclient64.dll`, which macOS Steam does not have. The command downloads Valve's `bins_misc_ubuntu12` client package
(about 28 MB) from `https://client-update.steamstatic.com/`, checks its size and SHA-256 against Valve's manifest, and
keeps only those three files and `SteamService.exe` (which the enabler runs for CEG games) in `~/Library/Application Support/gluon/legacycompat` (`GLUON_APP_SUPPORT` moves it). On
the next start the launcher copies `Steam.dll` to the root of the Steam library holding the game (uninstalling removes
that copy) and the two steamclient DLLs into the prefix's `C:\Program Files (x86)\Steam\`. Gluon.app does the same as
its first setup step; a repeated run downloads again only when Valve's package changed
([ADR 0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md),
[ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)). The files are never committed
or shipped.

## Register in Steam: `scripts/install-steam.sh`

```text
./scripts/install-steam.sh [--runtime <dir>] [--dry-run] [--skip-gptk] [--yes] [--set-default] [--with-wine11]
                           [--uninstall-enabler] [--uninstall-wine11]
```

```bash
./scripts/install-steam.sh --dry-run                       # preview what will change in Steam
./scripts/install-steam.sh --with-wine11 --set-default     # with Steam fully quit (Cmd+Q)
```

Both scripts are thin shims over the native Swift `gluon-setup` ([ADR 0022](adr/0022-setup-steps-native-in-swift.md);
`components/app`, built on first use or staged by `scripts/install-launcher.sh`); `Gluon.app` calls the same Swift code
directly.

Run it from **your own Terminal**: macOS App Management blocks background tools from modifying
`/Applications/Steam.app`.

`Steam.app` ships with the macOS Hardened Runtime, so Steam Play for Windows games is not available on an unmodified
bundle. The script backs up `Info.plist`, installs the enabler (`libgluon_enabler.dylib`, built from
`components/enabler`), ad-hoc re-signs `Steam.app` and links the tool into
`~/Library/Application Support/Steam/compatibilitytools.d/`. Everything is reversible:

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
| `--set-default` | also edit Steam's `config.vdf` (Steam must be quit; backed up first): makes Gluon the global Steam Play default (only for titles without a macOS build) |
| `--with-wine11` | also link `dist/gluon-wine11` as "Gluon (Wine 11)" |
| `--uninstall-enabler` | restore `Steam.app` |
| `--uninstall-wine11` | remove only the Wine 11 links |

Don't want to modify `Steam.app`? Gluon.app's "Open Steam in compatibility mode" attempts non-modifying injection.
Manual validation steps: [Testing in Steam](#testing-in-steam) below.

## Build the app and the DMG

```bash
./scripts/package-app.sh --version X.Y.Z   # -> dist/Gluon-<version>.dmg + .sha256
```

```text
./scripts/package-app.sh [--version X.Y.Z] [--skip-build] [--compression ulmo|ulfo|udzo] [--no-verify]
                         [-- <stage-runtime.sh flags>]
```

It runs `build.sh` (incremental), `scripts/stage-runtime.sh` (relocatable runtime in `build/runtime-stage/runtime`),
collects the legal files (including the LGPL source offer in `Contents/Resources/legal/SOURCE.txt`), runs
`components/app/build-app.sh`, audits that no D3DMetal/GPTK file is included, creates the DMG and verifies it. It never
touches Steam. Why it is built this way: [ADR 0017](adr/0017-swiftui-setup-app-distributed-as-dmg.md); screen design:
[design/app-ui.md](design/app-ui.md).

For UI work only, build the app without a runtime:

```bash
./components/app/build-app.sh --no-runtime     # -> build/app/Gluon.app (flags: --version X.Y.Z, --sign-outer-only; ad hoc unless `GLUON_SIGN_IDENTITY` is set)
```

`build-app.sh` generates `en.lproj` from the keys of `components/app/Resources/pt-BR.lproj/Localizable.strings` and
renders the icon.

## Native and Swift tests

- Native components: each has a `Makefile`, called by `scripts/build-steam.sh`, that includes `components/native.mk`
  (deployment target, warnings, `clang-tidy`) and has `make tidy`, which runs `clang-tidy` with the build flags. Their C
  and Objective-C code follows `.clang-format`, which `./scripts/lint.sh` checks. `make all` builds the dylibs into
  `dist/gluon/lib` (`lsteamclient` links `lsteamclient.so` into `dist/gluon/lib/wine/x86_64-unix`, and
  `steam-shim` builds `gluon_bridge.exe` with MinGW). `make test` builds and runs the unit tests of `enabler`,
  `overlay-shim` and `steam-shim` in `build/<name>`, and `make -C components/enabler probe` builds `anchor_probe`
  ([ANCHOR-MAINTENANCE.md](ANCHOR-MAINTENANCE.md)).
- `components/app` (`Gluon.app`: `GluonCore` action layer + SwiftUI UI, and the `gluon-setup` CLI):
  `cd components/app && swift test`
- `components/launcher` (`GluonKit` library and the `gluon` launcher): `cd components/launcher && swift test`
- The launcher is the only launcher ([ADR 0019](adr/0019-swift-only-launcher.md)): `./scripts/build.sh` and
  `scripts/stage-runtime.sh` both build it from source via `scripts/install-launcher.sh` (`dist/gluon/gluon`). Its unit
  tests cover env building, quirks, settings and prefix setup.

## Benchmarks

`./scripts/bench.sh <captain-spirit|little-nightmares|guacamelee|witcher3|appid:relative/exe> [tag]` launches a game
exactly like Steam does and records FPS, CPU and memory to `build/bench/results.tsv`. Method, A/B tables and rejected
ideas: [PERFORMANCE.md](PERFORMANCE.md). The display must be awake while it samples.

## CI and releases

- `.github/workflows/ci.yml` (push to `main` and pull requests, `macos-15`): SBOM check, `scripts/lint.sh --strict` with
  the pinned linters, the native unit tests, the Swift tests of the launcher and the app, and a UI-only app build with
  `codesign --verify`. `pr-title.yml` checks the pull request title, which becomes the squash commit subject.
- `.github/workflows/release.yml`: **to cut a release, publish a GitHub Release with a semver tag** (for example
  `v0.2.0`) and release notes; the full procedure, signing and credentials are in [RELEASING.md](RELEASING.md). The
  workflow derives the version from the tag, obtains the prebuilt runtime (see below), builds the DMG with
  `package-app.sh --version <version> --skip-build` and uploads `Gluon-<version>.dmg` and `.sha256` to that Release. It
  can also be started by hand (`workflow_dispatch`, with a version input), in which case the DMG is a workflow artifact.
  With the signing secrets (`CSC_LINK`, `CSC_KEY_PASSWORD`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, `APPLE_TEAM_ID`)
  the DMG is Developer ID signed and notarized and a release without a working identity fails; without them it is ad hoc
  and the release notes say so ([ADR 0023](adr/0023-developer-id-signed-and-notarized.md),
  [RELEASING.md](RELEASING.md)). Signing is optional for everything else.

### Prebuilt runtime

The slow part (Wine and friends, `dist/gluon`) is a content-addressed GitHub pre-release `runtime-<hash12>`, where the
hash is `scripts/runtime-hash.sh` ([ADR 0021](adr/0021-content-addressed-prebuilt-runtime.md)). `release.yml` reuses it
when the runtime inputs did not change (an app-only release takes minutes) and builds and publishes it first otherwise
(about 45 minutes). `runtime.yml` also runs on every push to `main` and publishes it when it does not exist yet, so the
next release is usually fast. Local work is unchanged (`./scripts/build.sh`).

- **Inputs of the hash:** defined in one place (`scripts/runtime-hash.sh` `INPUT_PATHS`): the SBOM components the
  default build uses (not `wine-upstream`), the git-tracked build scripts (`scripts/build*.sh`,
  `scripts/stage-graphics.sh`, `scripts/stage-wine-addons.sh`, `scripts/prepare-lsteamclient.sh`, `scripts/deps.sh`, `scripts/runtime-hash.sh`,
  `scripts/lib/common.sh`, `scripts/lib/build-prefix.sh`), `patches/wine-cx`, `patches/lsteamclient`, `components/native.mk`,
  `components/{enabler,overlay-shim,overlay-glfix,overlay-loader,lsteamclient,steam-shim,shared}`, `manifests/`, the
  `third_party/dobby` submodule gitlink, and `RUNTIME_FORMAT`. `components/app`, `components/launcher`, tests, docs,
  workflows, `stage-runtime.sh`, and `package-app.sh` are deliberately not inputs. Run `scripts/runtime-hash.sh --list`
  to print the exact hashed manifest.
- **Force a runtime rebuild** without changing an input (new runner image, toolchain change, suspicious artifact): bump
  `RUNTIME_FORMAT` in `scripts/runtime-hash.sh` and push. Old `runtime-*` releases can be deleted by hand; the next run
  rebuilds what it needs.
- **Check locally:** `scripts/runtime-hash.sh` (`--list` shows the hashed manifest),
  `scripts/runtime-artifact.sh exists`. To try the fast path offline: `scripts/runtime-artifact.sh pack <dir>`, then
  `scripts/runtime-artifact.sh fetch <hash> <dir>/gluon --from-dir <dir>` and
  `package-app.sh --skip-build -- --src <dir>/gluon`.
- **Dependabot submodule bumps** change the gitlink but not the SBOM: run `scripts/deps.sh sync` and commit (CI's
  `deps.sh check` says so). That changes the hash, so the merge to `main` builds a new runtime.
- `package-app.sh --skip-build` skips only `build.sh` (it still stages `dist/gluon`); `--reuse-stage` reuses the stage
  as it is. Tags `runtime-*` are created with `GITHUB_TOKEN`, which does not trigger other workflows, and `release.yml`
  ignores `published` events for those tags.

### Packaging details

- Flow: `build.sh`, `stage-runtime.sh`, legal files (`LICENSE`, `LICENSES.md`, and `SOURCE.txt` generated from
  `sbom.cdx.json` plus the packaged commit), `components/app/build-app.sh` (ad hoc by default: with `--sign-outer-only`
  inner Mach-O files that already verify are not re-signed and one outer signature is added; with `GLUON_SIGN_IDENTITY`
  or `--sign` every Mach-O is signed with the identity, a timestamp, the hardened runtime and
  `components/app/Runtime.entitlements` or `Gluon.entitlements`, and `--sign-outer-only` is ignored), a D3DMetal/GPTK
  audit that fails the build, then `hdiutil create`. With an identity the DMG is signed too; with `APPLE_ID`,
  `APPLE_APP_SPECIFIC_PASSWORD` and `APPLE_TEAM_ID` it is notarized (`notarytool --wait`) and stapled, and the `.sha256`
  is computed after stapling (`--no-notarize` skips this; `GLUON_REQUIRE_SIGNING=1` makes a missing identity or
  credentials fatal). Only the DMG is notarized.
- DMG contents (volume `Gluon <version>`): `Gluon.app`, an `Applications` symlink, `Licenses/` and `Read me first.txt`
  (English and Portuguese). Compression is ULMO (LZMA) by default, about 150 MB from a 700 MB app (ULFO and UDZO are
  larger); there is no Finder layout because that needs a live Finder.
- Verification in the script: `hdiutil verify`, a read-only mount, structure, no D3DMetal,
  `codesign --verify --deep --strict`; for a signed build also the Team ID and hardened-runtime flag, `stapler validate`
  and `spctl`. A quarantined ad-hoc copy is rejected by `spctl`; that is expected without a Developer ID
  ([ADR 0023](adr/0023-developer-id-signed-and-notarized.md)). `AppLocation.isUnstable` matches `/Volumes/` and
  `/AppTranslocation/`.

## Testing in Steam

Manual validation of a build inside the real Steam client. These steps modify files under your Steam directory, so run
them yourself.

1. **Choose how to register Gluon:**
   - *With the app:* open `Gluon.app` from `/Applications` (never from `/Volumes/...`) and pick **Install into Steam**
     or **Try it without changing Steam**.
   - *With the script:* `./scripts/install-steam.sh --dry-run`, then `./scripts/install-steam.sh` (see above).
   - *Manually, without touching `Steam.app`:* `mkdir -p "$HOME/Library/Application Support/Steam/compatibilitytools.d"`
     and `ln -sfn "$PWD/dist/gluon" "$HOME/Library/Application Support/Steam/compatibilitytools.d/gluon_proton"`. Steam
     only lists tools for Windows games when the enabler (`dist/gluon/lib/libgluon_enabler.dylib`) enables Steam Play,
     which is what the first two options install ([ADR 0028](adr/0028-own-enabler.md)).
2. **DirectX 12 games** need the imported GPTK (above). DirectX 9 and 11 work out of the box; DXVK and vkd3d-proton need
   KosmicKrisp, which is not staged yet ([STATUS.md](STATUS.md)).
3. **Optional Wine 11 variant:** `./scripts/build.sh --wine=upstream`, `GLUON_DIST=dist/gluon-wine11 ./scripts/smoke.sh`
   (expected: ver PASS, D3D11 via DXMT PASS, D3D12 via D3DMetal SKIP),
   `./scripts/install-steam.sh --with-wine11 --skip-gptk`. Undo with `--uninstall-wine11`. Use it for D3D9/D3D11 games
   that behave better on stock Wine 11.
4. **Select Gluon:** restart Steam, right-click a game, **Properties**, **Compatibility**, tick **Force the use of a
   specific Steam Play compatibility tool**, choose **Gluon** (or **Gluon (Wine 11)**), then **Play**. The choice is per
   game; delete `compatdata/<appid>/pfx` when switching variants if a prefix misbehaves.
5. **Collect logs:** set the launch option `/usr/bin/env GLUON_LOG=1 %command%` and read
   `~/Library/Application Support/gluon/last-run.log` ([CONFIGURATION.md](CONFIGURATION.md)). For loaded DLLs use
   `/usr/bin/env GLUON_D3D11=dxmt WINEDEBUG=+loaddll %command%`.

## Logs

- Build logs: `build/logs/`.
- Game runs: `~/Library/Application Support/gluon/last-run.log` (override with `GLUON_LOG_FILE`; see
  [CONFIGURATION.md](CONFIGURATION.md)).
- Setup app: `~/Library/Logs/Gluon/setup.log`.
- Benchmarks: `build/bench/`.

## Testing the app's first launch

A DMG downloaded in a browser is quarantined. A Developer ID signed and notarized release (see
[RELEASING.md](RELEASING.md)) only asks the user to confirm opening it; an ad-hoc build (the default locally, and
releases up to 0.1.5) is rejected by Gatekeeper until the user chooses Open Anyway. For repeat tests without the dialog:
`xattr -dr com.apple.quarantine /Applications/Gluon.app`.
