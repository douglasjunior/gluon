# Building Gluon from source

Most people should install the released `Gluon.dmg` (see the [README](../README.md)). This page is for developers
who want to build, test or package Gluon themselves. Project conventions are in [CONTRIBUTING.md](../CONTRIBUTING.md);
how the pieces fit together is in [ARCHITECTURE.md](ARCHITECTURE.md).

## Requirements

- An Apple Silicon Mac. Development and testing so far were done on macOS 27.2 (Apple M5). Gluon targets macOS
  15+ (`MIN_MACOS` in `components/native.mk`, which DXMT is built for too), 26+ for the `arm64` variant (`min_macos` in
  `scripts/lib/common.sh`). GPTK 4.0 is recommended on macOS 27+, GPTK 3.0 is
  the stable fallback.
- Xcode Command Line Tools (`clang`, `make`, `patch`, `swift`).
- Homebrew packages: `bison flex pkgconf cmake zstd meson ninja nasm`. `meson`, `ninja` and `nasm` build GStreamer and
  FFmpeg (below); `cmake` builds Dobby for the tool and FEX for the `arm64` runtime.
- For the `cx` runtime: **Rosetta 2** (its Wine runs as x86_64 under Rosetta 2; `build.sh` checks `arch -x86_64`) and
  Homebrew's `mingw-w64`. CI checks that MinGW, which shapes the shipped DLLs, is the version pinned in
  `scripts/check-build-tools.sh`; run it to compare yours.
- For the `arm64` runtime: `python3`. Its cross compiler, llvm-mingw, is a pinned download (`sbom.cdx.json`) that
  `build.sh` extracts into `build/llvm-mingw`. Its `wine.app` needs a Developer ID identity and a provisioning profile
  to start ([below](#signing-the-arm64-wineapp)).
- `meson`, `ninja` and `nasm` (Homebrew) for GStreamer, FFmpeg and DXMT, plus Apple's **Metal Toolchain**, which DXMT
  needs to compile its Metal shaders (`xcrun -sdk macosx metal --version` must work; if not,
  `xcodebuild -downloadComponent MetalToolchain`).
- The native macOS Steam client, to test through Steam.

The build scripts never install host packages: when something is missing they stop and print what is needed. Homebrew
`bison`/`flex` are put first on `PATH` automatically (`/opt/homebrew/opt/...`).

## What gets built

Gluon is one Steam compatibility tool and one runtime per Wine variant ([ADR 0057](adr/0057-downloaded-runtimes-and-per-game-variant.md)):

```text
dist/
  tool/                    scripts/build-tool.sh: the Steam tool gluon_proton ("Gluon")
    gluon                  the Swift launcher (components/launcher); toolmanifest.vdf runs "/gluon %verb%"
    compatibilitytool.vdf  toolmanifest.vdf
    lib/libgluon_enabler.dylib
    share/gluon/anchors/   the enabler's anchor files
  runtimes/
    cx/                    scripts/build.sh --variant=cx: CodeWeavers' LGPL Wine, x86_64 under Rosetta 2
    arm64/                 scripts/build.sh --variant=arm64: WineHQ Wine as ARM64EC, with FEX
      bin/ lib/ share/     Wine, the libraries it loads, the graphics backends, lsteamclient, the bridge, the overlay
                           libraries, Wine Mono and Gecko; share/gluon/variant names the variant
```

The launcher picks a runtime per game; how is in ADR 0057. `GLUON_RUNTIME_ROOT=<runtime dir>` makes it use that
directory, which is how `smoke.sh` and `bench.sh` run a runtime of `dist/runtimes`.

## Build the tool: `scripts/build-tool.sh`

```bash
./scripts/build-tool.sh        # -> dist/tool/
```

It builds the launcher with `swift build -c release`, the enabler with its Dobby library, and copies the manifests. It
takes seconds once Dobby is built, so it rebuilds `dist/tool` from empty on every run.

## Build a runtime: `scripts/build.sh`

```bash
./scripts/build.sh                      # the cx runtime -> dist/runtimes/cx/
./scripts/build.sh --variant=arm64      # the arm64 runtime -> dist/runtimes/arm64/
./scripts/build.sh --clean              # remove the variant's Wine build and runtime first
```

The variant decides everything the build derives from it in one place, `use_variant` in `scripts/lib/common.sh`: the
architecture of its Unix side (`MAC_ARCH`, x86_64 or arm64), its runtime tree, its Wine source and build trees and the
prefixes of the libraries below. `build.sh` exports `VARIANT` for the scripts it runs.

Downloads are verified against the SHA-256 pins in `sbom.cdx.json` (read through `scripts/deps.sh`) and cached in
`build/dl/`. Long builds log to `build/logs/`. `build.sh` also builds the test samples into `tests/samples/bin`.

`scripts/build-wine-libs.sh` (run by `build.sh`) builds the libraries Wine loads at run time, for the variant's Unix
side: GnuTLS with nettle for schannel and FreeType for fonts. They go to `build/wine-libs-<arch>`, are cached under a
stamp of their pins and build flags, and are staged in the runtime's `lib`, where the launcher's
`DYLD_FALLBACK_LIBRARY_PATH` lets Wine's `dlopen` find them. `build.sh` configures Wine against that prefix with
`--with-freetype`, so a Wine built without FreeType is an error, and its stamp includes the libraries and the configure
arguments. `make install` puts Wine's fonts in the runtime's `share/wine/fonts`, which Wine loads directly; the fonts
installed on the Mac are listed by CoreText (`load_mac_fonts` in `dlls/win32u/freetype.c`) and read through FreeType
([ADR 0038](adr/0038-ship-freetype-and-wine-fonts.md)).

`scripts/build-gstreamer.sh` (also run by `build.sh`, after the script above) builds the media backend of Wine's
`winegstreamer`: GLib, GStreamer with the plugins listed in the script, and an LGPL FFmpeg with the decoders games need
plus gst-libav, from pinned archives with meson, ninja and nasm. They go to `build/gstreamer-<arch>` under a stamp of
the pins and the script, and are staged in the runtime's `lib` (libraries) and `lib/gstreamer-1.0` (plugins) with
`@rpath` install names and `@loader_path` rpaths, which the script checks. Wine is configured `--with-gstreamer`, so a
missing GStreamer is a configure error, and its stamp includes this prefix. The launcher points GStreamer at the staged
plugins only ([ADR 0046](adr/0046-ship-gstreamer-media-backend.md), [CONFIGURATION.md](CONFIGURATION.md)). To change a
decoder or plugin, edit its list at the top of the script. `tests/samples/media/generate.sh` rebuilds the two clips
`smoke.sh` decodes.

For `arm64`, `scripts/build-fex.sh` builds FEX from the source `scripts/prepare-fex.sh` assembles: the upstream FEX
commit, the submodules its Windows targets link (each a pinned archive in `sbom.cdx.json`), FEX-darwin's patch queue
checked against the SHA-256 in its `Darwin/provenance.json`, and `patches/fex/`. Nothing is cloned at build time.

`third_party/dobby` is a git submodule used by `components/enabler` (`scripts/build-tool.sh` builds `dobby_static` for
`arm64` directly with CMake). `third_party/dxmt` is DXMT's source at the pinned release (`v0.81`);
`scripts/build-dxmt.sh` copies it to `build/dxmt-<variant>/`, applies `patches/dxmt/`, and builds the 64-bit and
32-bit DLLs and `winemetal.so` against the Wine just installed in the variant's dist, with meson. DXMT's
`winemetal.so` links the static libraries of LLVM 15 (the pinned `llvm-project` version), so `scripts/build-llvm.sh`
first builds only those libraries, no LLVM tools, from the pinned archive into `build/llvm-<arch>`, for the Mac
architecture the variant runs on (`x86_64` for `cx`, `arm64` for `arm64`). That is the longest step of a first build;
it is skipped while a stamp of its inputs is unchanged. Clone with `git clone --recurse-submodules`, or run
`git submodule update --init --recursive` in an existing checkout (DXMT needs its `include/native/directx` submodule).
`scripts/deps.sh check` validates the pins (needs `jq`).

### Signing the arm64 wine.app

The `arm64` runtime's `wine.app` (bundle id `io.github.douglasjunior.gluon.wine`) asks for an entitlement that only a
provisioning profile grants: FEX needs 4 KB pages, and without the profile macOS refuses to start `wine.app`. Wine's
build signs the bundle ad hoc; `build.sh` signs the installed bundle again on every run (`sign_wine_app` in
`scripts/lib/common.sh`), with its entitlements from the patched Wine source and the profile embedded. The App ID and
the profile are created once, as [RELEASING.md](RELEASING.md#the-arm64-wineapp-app-id-and-profile) describes.

| Variable | Effect |
| --- | --- |
| `GLUON_SIGN_IDENTITY` | the Developer ID Application identity (its name or SHA-1) |
| `APPLE_TEAM_ID` | without `GLUON_SIGN_IDENTITY`: the `Developer ID Application: ... (<team>)` identity in the keychains |
| `GLUON_PROVISIONING_PROFILE` | path of the Developer ID provisioning profile of `io.github.douglasjunior.gluon.wine`; its App ID is checked |
| `GLUON_ALLOW_ADHOC_SIGN=1` | build `arm64` without an identity or a profile: `wine.app` is signed ad hoc, which compiles but does not start on an unmodified macOS. For forks without an Apple Developer account, and for CI, which builds ad hoc and signs the staged runtime afterwards |

Without an identity and a profile, and without `GLUON_ALLOW_ADHOC_SIGN=1`, `build.sh --variant=arm64` stops before it
builds. The `cx` runtime needs none of them.

### Worktrees and the compiler cache

A new git worktree does not rebuild what another worktree of the same repository has already built with the same
inputs ([ADR 0052](adr/0052-reuse-builds-across-worktrees.md)). Before a cached step builds, it looks in the other
worktrees (`git worktree list`, the main checkout first) for a result whose `.gluon-stamp` equals the stamp it would
write, and copies it with APFS clones (`cp -c`: no space used until a file changes, and modification times kept, so
`make` sees the copy as up to date). The other worktree is only read, and a copy is this worktree's own.

| Reused | Matched by |
| --- | --- |
| `build/dl/<archive>` | the SHA-256 pin in `sbom.cdx.json` (`scripts/deps.sh fetch`) |
| `build/wine-libs-<arch>`, `build/gstreamer-<arch>`, `build/llvm-<arch>` | `prefix_inputs_stamp` in `scripts/lib/build-prefix.sh` |
| `build/dxmt-<variant>/stage` | `stamp` in `scripts/build-dxmt.sh`: the DXMT commit, `patches/dxmt`, the LLVM and Wine stamps and the compiler versions |
| `third_party/wine-<variant>` with `build/wine-<variant>` | `wine_stamp` in `scripts/build.sh`, written in the build tree once `make` has finished |
| `build/dobby-arm64` | the Dobby commit and CMake arguments (`build_dobby` in `scripts/build-tool.sh`) |

Other cached steps are only kept in their own worktree: `build/llvm-mingw` (stamped with the archive's SHA-256),
`build/fex-darwin-repo`, `build/fex-src` and `build/fex-build` (`fex_stamp` in `scripts/build-fex.sh`: the pinned
archives, the page size, the deployment target, `patches/fex` and the two FEX scripts). What a component's Makefile
builds (`build/enabler`, `build/lsteamclient-unix-*`, ...) is not reused: its dependency files hold absolute paths. It
builds in seconds or goes through the compiler cache.

A cached step can be reused only if its stamp records every input (CONTRIBUTING.md, "Cached build steps record their
inputs") and nothing a consumer reads from its output names the checkout:

- Wine is configured through a relative path to its source, finds the prefixes through relative `pkg-config` paths
  and has a placeholder prefix; it installs with `make install prefix=dist/runtimes/<variant>`. It is configured without
  signing arguments, so the build tree does not depend on the identity. `build.sh` stops if the Makefile names the
  checkout. The debug information of the Windows DLLs still records the directory they were compiled in, which is
  harmless.
- The prefixes' `.pc` files name their location as `${pcfiledir}/../..`, and the GnuTLS libraries are relinked by
  name when they are staged.
- Dobby's CMake files name the checkout, but only `libdobby.a` is used.

A new cached step that should be reused calls `reuse_from_worktree` (`scripts/lib/common.sh`) after its own stamp check,
and writes its stamp only once nothing writes into its output any more. The Wine trees are written by several steps
(`make`, `make install`, the lsteamclient steps of `build-steam.sh`), so `build.sh` removes their stamp when it starts
and writes it back after the last of them: a worktree that is building is never copied from.

The compiler cache is [ccache](https://ccache.dev) (`brew install ccache`), used when it is installed: `build.sh` puts
`build/ccache-bin` first on `PATH`, with a link to ccache for each installed compiler the builds call by name (`clang`,
`cc`, and for `cx` the MinGW `gcc` and `g++`), so Wine, the prefixes and the components compile through it without
naming it. It also sets `CCACHE=1`, which makes llvm-mingw's target wrappers of the `arm64` build
(`i686-w64-mingw32-clang` and the others) run their clang through ccache: they call it by absolute path, so no link on
`PATH` reaches it. Its cache is ccache's own, outside the repository and shared by every checkout (`ccache -s` shows
where and how full); paths under the repository root are hashed relative to it, so worktrees share hits.

| Variable | Effect |
| --- | --- |
| `GLUON_REUSE_WORKTREES=0` | build everything in this worktree, copying nothing from the others |
| `GLUON_CCACHE=0` | compile without ccache even when it is installed |

To build a step in this worktree instead of taking it again, delete its directory (`./scripts/build.sh --clean`
deletes the Wine build) and build with `GLUON_REUSE_WORKTREES=0`. Deleting a copy never touches the worktree it came
from. `ccache -C` empties the compiler cache.

## Test: `scripts/smoke.sh`

```bash
./scripts/smoke.sh                                              # the cx runtime, PASS / FAIL / SKIP per check
./scripts/smoke.sh --variant=arm64                              # the arm64 runtime
GLUON_RUNTIME_ROOT=build/runtime-stage/cx/runtime ./scripts/smoke.sh   # any other runtime directory
```

It runs `dist/tool/gluon` (build it first with `scripts/build-tool.sh`) with `GLUON_RUNTIME_ROOT` set to the runtime
under test, `dist/runtimes/<variant>` unless the variable is already set. Exit code 1 only when a required item fails.
`PASS D3D12 via D3DMetal` appears only when GPTK is imported and the variant supports D3DMetal, otherwise `SKIP`. The
items that run a program (the offscreen D3D9/D3D11/D3D12 samples, the text metrics sample, the media sample that
decodes MPEG-1 and WMV clips through GStreamer, an HTML document through Wine Gecko in 32-bit and 64-bit form) use
samples built from `tests/samples/` by `scripts/build-samples.sh`; the Wine Mono item compiles its own C# sample with
Wine Mono's compiler.

## Import Apple's Game Porting Toolkit: `scripts/import-gptk.sh`

```bash
./scripts/import-gptk.sh --open                          # opens Apple's GPTK download page
./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg
```

D3DMetal is never redistributed or committed ([ADR 0032](adr/0032-gptk-import-only-no-redistribution.md)). The toolkit
goes to Gluon's data folder, `~/Library/Application Support/gluon/gptk` (`GLUON_APP_SUPPORT` moves the data folder),
where the launcher finds it for every runtime. The script is a thin shim over `gluon-setup import-gptk`.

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

```bash
./scripts/install-steam.sh --dry-run          # preview what will change in Steam
./scripts/install-steam.sh --set-default      # with Steam fully quit (Cmd+Q)
```

The script installs this checkout's build: it runs `gluon-setup install --tool dist/tool --runtime <variant>=dist/runtimes/<variant>`
with one `--runtime` for each runtime that is built, followed by the options it was given. Setup copies the tool into
Gluon's data folder, links each development runtime there as `runtimes/<variant>` and links the tool into
`~/Library/Application Support/Steam/compatibilitytools.d/gluon_proton`. Passing `--tool` or `--runtime` yourself
replaces the defaults. `scripts/gluon-setup.sh install --help` lists the options.

`scripts/install-steam.sh`, `scripts/import-gptk.sh` and `scripts/fetch-legacycompat.sh` are shims over the native Swift
`gluon-setup` ([ADR 0022](adr/0022-setup-steps-native-in-swift.md)), which `scripts/gluon-setup.sh` builds from
`components/app` on every run, so a checkout never runs a stale copy. It is a development tool and does not ship:
`Gluon.app` calls the same Swift code directly.

Run it from **your own Terminal**: macOS App Management blocks background tools from modifying
`/Applications/Steam.app`.

`Steam.app` ships with the macOS Hardened Runtime, so Steam Play for Windows games is not available on an unmodified
bundle. Setup backs up `Info.plist`, installs the enabler (`libgluon_enabler.dylib` of the tool), ad-hoc re-signs
`Steam.app` and links the tool. Everything is reversible, from Gluon.app or with the setup CLI's uninstall command.

Don't want to modify `Steam.app`? Gluon.app's "Open Steam in compatibility mode" attempts non-modifying injection.
Manual validation steps: [Testing in Steam](#testing-in-steam) below.

## Build the app and the DMG

```bash
./scripts/package-app.sh --version X.Y.Z   # -> dist/Gluon.dmg + .sha256
```

```text
./scripts/package-app.sh [--version X.Y.Z] [--compression ulmo|ulfo|udzo] [--no-verify] [--sign <identity>]
                         [--no-notarize]
```

It runs `build-tool.sh`, collects the legal files (including the LGPL source offer in `Contents/Resources/legal/SOURCE.txt`), runs `components/app/build-app.sh`,
audits that no D3DMetal/GPTK file is included, creates the DMG and verifies it. It never touches Steam. Why it is built
this way: [ADR 0017](adr/0017-swiftui-setup-app-distributed-as-dmg.md) and ADR 0057; screen design:
[design/app-ui.md](design/app-ui.md).

The app alone:

```bash
./scripts/build-tool.sh
./components/app/build-app.sh --version X.Y.Z         # -> build/app/Gluon.app
```

```text
build/app/Gluon.app/Contents/
  MacOS/Gluon
  Info.plist                GluonRuntimeTeamIdentifier: the Apple team of the signing identity (empty when ad hoc)
  Resources/tool/           dist/tool, which setup copies into Gluon's data folder
  Resources/legal/          LICENSE, LICENSES.md, SOURCE.txt (package-app.sh)
```

The app holds no runtime and no list of runtimes: it fetches the signed runtime catalog
([Runtime catalog](#runtime-catalog)) and installs only runtimes signed by the team in its `Info.plist`. A build signed
ad hoc has no team and installs no downloaded runtime; it is enough for UI work and for runtimes linked with
`install-steam.sh` (`gluon-setup install`). `build-app.sh` signs ad hoc unless `GLUON_SIGN_IDENTITY` is set, generates
`en.lproj` from the keys of `components/app/Resources/pt-BR.lproj/Localizable.strings` and renders the icon.

## Native and Swift tests

- Native components: each has a `Makefile`, called by `scripts/build-steam.sh` or `scripts/build-tool.sh`, that includes
  `components/native.mk` (deployment target, warnings, `clang-tidy`) and has `make tidy`, which runs `clang-tidy` with
  the build flags. Their C and Objective-C code follows `.clang-format`, which `./scripts/lint.sh` checks. `make all`
  builds into the runtime (`dist/runtimes/cx` unless the caller passes `OUT`; `lsteamclient` links `lsteamclient.so`
  for the variant's `MAC_ARCH`, `steam-shim` builds `gluon_bridge.exe` with MinGW) or, for the enabler, into
  `dist/tool`. `make test` builds and runs the unit tests of `enabler`, `overlay-shim` and `steam-shim` in
  `build/<name>`, and `make -C components/enabler probe` builds `anchor_probe`
  ([ANCHOR-MAINTENANCE.md](ANCHOR-MAINTENANCE.md)).
- `components/app` (`Gluon.app`: `GluonCore` action layer + SwiftUI UI, and the `gluon-setup` CLI):
  `cd components/app && swift test`
- `components/launcher` (`GluonKit` library and the `gluon` launcher): `cd components/launcher && swift test`
- The launcher is the only launcher ([ADR 0019](adr/0019-swift-only-launcher.md)); `scripts/build-tool.sh` builds it.

## Benchmarks

`./scripts/bench.sh <captain-spirit|little-nightmares|guacamelee|witcher3|appid:relative/exe> [tag]` launches a game
exactly like Steam does, with `dist/tool/gluon` and the runtime in `GLUON_RUNTIME_ROOT` (default `dist/runtimes/cx`),
and records FPS, CPU and memory to `build/bench/results.tsv`. Method, A/B tables and rejected ideas:
[PERFORMANCE.md](PERFORMANCE.md). The display must be awake while it samples.

## CI and releases

- `.github/workflows/ci.yml` (push to `main` and pull requests, `macos-15`): SBOM check, `scripts/lint.sh --strict` with
  the pinned linters, the native unit tests, the Swift tests of the launcher and the app, and a build of the tool and
  the app, with `codesign --verify`. `pr-title.yml` checks the pull request title, which becomes
  the squash commit subject.
- `.github/workflows/runtime.yml`: **a runtime release** (a GitHub release or pre-release tagged `runtime-vX.Y.Z`)
  builds, signs, notarizes and publishes the runtimes and the runtime catalog (below,
  [ADR 0062](adr/0062-runtimes-and-app-released-separately.md)). Nothing is built or published on a push.
- `.github/workflows/release.yml`: **to cut a release, publish a GitHub Release with a semver tag** (for example
  `v0.2.0`) and release notes; the full procedure, signing and credentials are in [RELEASING.md](RELEASING.md). The
  workflow derives the version from the tag, builds the DMG (which holds no runtime) with
  `package-app.sh --version <version>` and uploads `Gluon.dmg` and `.sha256` to that Release. It can also be started by hand
  (`workflow_dispatch`, with a version input), in which case the DMG is a workflow artifact. With the signing secrets
  the DMG is Developer ID signed and notarized and a release without a working identity fails; without them it is ad
  hoc and the release notes say so ([ADR 0023](adr/0023-developer-id-signed-and-notarized.md)).

### Published runtimes

The `arm64` runtime is built for macOS 26 and so on a `macos-26` runner (`cx`: macOS 15, `macos-15`); the floor of each
variant is `min_macos` in `scripts/lib/common.sh` ([ADR 0056](adr/0056-native-arm64-variant-with-fex.md)).

Each variant's runtime is a content-addressed GitHub pre-release `runtime-<variant>-<hash12>`, where the hash is
`scripts/runtime-hash.sh --variant <variant>` ([ADR 0021](adr/0021-content-addressed-prebuilt-runtime.md), per variant
since ADR 0057). The release holds `gluon-runtime-<variant>-<hash>.tar.xz`, whose top-level directory is `runtime/`,
its `.sha256` and a CycloneDX SBOM of the variant's components. The runtime in it is staged, signed and notarized, and
its `share/gluon/runtime-hash` holds the hash.

`runtime.yml` runs when a runtime release (`runtime-vX.Y.Z`) is published as a pre-release (`prereleased`) or as a
release (`released`, also when a pre-release becomes one), and on `workflow_dispatch`. A `plan` job computes both hashes
and looks for their releases; a matrix job over the variants that have
none builds each one (`cx` on Rosetta 2 with Homebrew's MinGW, `arm64` with the pinned llvm-mingw). Its first step looks
for the release again and ends the job when another run published it meanwhile. Then:

1. `scripts/build.sh --variant=<variant>` with `GLUON_ALLOW_ADHOC_SIGN=1` and no secret in the environment: the
   multi-hour build of third-party code never sees the signing material, and the `arm64` `wine.app` is signed ad hoc.
2. `scripts/stage-runtime.sh --variant=<variant>`: the relocatable, stripped runtime in
   `build/runtime-stage/<variant>/runtime`, with `share/gluon/runtime-hash`. It never re-signs `wine.app`. It fails when
   the strip tool of the variant's MinGW is missing.
3. With all the signing secrets (`CSC_LINK`, `CSC_KEY_PASSWORD`, the three `APPLE_*` and, for `arm64`,
   `GLUON_PROVISIONING_PROFILE_BASE64`): `scripts/ci-signing.sh` imports the certificate and the profile only now,
   `scripts/sign-runtime.sh <dir>` signs every Mach-O again with the Developer ID and the hardened runtime (the Wine
   loaders also with `components/app/Runtime.entitlements`), then the `arm64` `wine.app` with its own entitlements and
   the profile, checks that no ad hoc signature is left and notarizes the tree as a zip; `ci-signing.sh cleanup`
   removes the keychain and the profile at the end ([RELEASING.md](RELEASING.md#signing)).
4. `scripts/runtime-artifact.sh --variant <variant> pack build/runtime-pack --src <dir>`.
5. `scripts/runtime-artifact.sh --variant <variant> publish build/runtime-pack`, tagging the built commit
   (`--target`), for a runtime release whose runtime was signed and notarized. A draft release of the tag that an interrupted publish left (older than an hour) is deleted
   first, and only published releases count as existing. Otherwise the packed runtime is a workflow artifact. Only
   signed and notarized runtimes are published, because the signature is not an input of the hash.
- **Concurrency:** the build job waits in a group per variant and hash; GitHub keeps one running and one waiting run per
  group and cancels an older waiting one, which does no harm because the newer one does the same work. The catalog job
  fails when a runtime of its hashes is not published, so such a cancellation never leaves a runtime release without
  its catalog unnoticed.
- **Build tools:** the Homebrew formulas the build installs (`bison flex pkgconf cmake zstd meson ninja nasm`) are not
  pinned: Homebrew installs only the current version of a formula, so a pin could only be checked, not installed, and
  the runner image brings whatever it has. Only the compilers that shape the shipped bytes are pinned, because they
  can be checked: MinGW for `cx` (`scripts/check-build-tools.sh`) and llvm-mingw for `arm64` (`sbom.cdx.json`).
  A runtime built with other versions of the rest is accepted as the same runtime; bump the runtime format (below) when
  a tool update should rebuild them.

- **Inputs of a hash:** defined in one place, `scripts/runtime-hash.sh`: the variant's SBOM components
  (`runtime_components` in `scripts/lib/common.sh`), the build and staging scripts and `scripts/lib/`, the signing and
  packing of the published runtime (`sign-runtime.sh`, `components/app/Runtime.entitlements`, `runtime-artifact.sh`),
  the variant's patches (`patches/wine-<variant>`, and `patches/fex` with `build-fex.sh` and `prepare-fex.sh` for `arm64`),
  `patches/lsteamclient`, `patches/dxmt`, `scripts/build-dxmt.sh`, `scripts/build-llvm.sh`, `third_party/dxmt`,
  `components/native.mk`, the native components the runtime holds
  (`overlay-shim`, `overlay-glfix`, `overlay-loader`, `lsteamclient`, `steam-shim`, `shared`), `LICENSE` and
  `docs/LICENSES.md` (staged into the runtime), the variant's name and `RUNTIME_FORMAT`. The tool (launcher, enabler,
  manifests), the app, tests, docs, workflows, `ci-signing.sh`, `sign-catalog.sh` and `package-app.sh` are not inputs, so the runtime
  published from any branch is what any other run with the same hash publishes.
  `scripts/runtime-hash.sh --variant <variant> --list` prints the hashed manifest.
- **Runtime format:** `RUNTIME_FORMAT` in `scripts/runtime-hash.sh` is an input of every hash and the `runtimeFormat`
  the catalog publishes; `RuntimeMarker.format` in `components/launcher` is the same number on the Swift side, and
  `scripts/lint.sh` (`runtime-format`) checks that they agree. Gluon.app installs only runtimes of its own format, so a
  bump means that users keep their runtimes until they update Gluon. Bump both when a runtime needs a launcher or app
  that knows its new layout, or to force a rebuild without changing an input (new runner image, toolchain change,
  suspicious artifact). Old `runtime-*` releases can be deleted by hand; the next run
  rebuilds what it needs.
- **Locally:** `scripts/runtime-artifact.sh --variant <variant> exists`, `fetch <hash>` (into `dist/runtimes/<variant>`)
  and `ensure` (fetches the released runtime of the current hash, or builds it). To try a pack offline:
  `stage-runtime.sh`, then `runtime-artifact.sh pack <dir>`, `fetch <hash> <dest> --from-dir <dir>` and
  `runtimes-json --runtime-format <n> --sequence <n> <variant>=<hash> --from-dir <dir>`.
- **Dependabot submodule bumps** change the gitlink but not the SBOM: run `scripts/deps.sh sync` and commit (CI's
  `deps.sh check` says so).
- Tags `runtime-<variant>-<hash12>` and `runtime-catalog` are created with `GITHUB_TOKEN`, which does not trigger other
  workflows. `release.yml` ignores every `runtime-*` tag, and `runtime.yml` acts only on `runtime-v*`.

### Runtime catalog

Gluon.app installs the runtimes the signed runtime catalog lists ([ADR 0057](adr/0057-downloaded-runtimes-and-per-game-variant.md)):
`runtimes.json` and `runtimes.json.sig`, the assets of the pre-release `runtime-catalog`, at
`https://github.com/douglasjunior/gluon/releases/download/runtime-catalog/runtimes.json` (and `.sig`).

```text
{"format":2,"sequence":<n>,"runtimes":{"<variant>":{"hash","url","sha256","size","runtimeFormat"},...}}
```

- **Written** by `scripts/runtime-artifact.sh runtimes-json --runtime-format <n> --sequence <n> cx=<hash> arm64=<hash>`
  for the released runtimes of those hashes: the download URL, SHA-256 and size of each `.tar.xz` and the runtime format
  they were built with. `GITHUB_REPOSITORY` names the repository (default: the one `gh` sees).
- **Signed** by `scripts/sign-catalog.sh sign runtimes.json` with `GLUON_CATALOG_SIGNING_KEY` (base64 of a raw 32-byte
  Ed25519 seed): `runtimes.json.sig` is the base64 Ed25519 signature over the file's exact bytes.
  `sign-catalog.sh verify runtimes.json [<public key>]` checks it, by default against the key the app embeds
  (`CatalogPublicKey.embedded` in `components/app`). The signing runs `scripts/lib/catalog-signing.swift` with `swift`
  (CryptoKit), so it needs nothing beyond Xcode's toolchain.
- **Published** by the `catalog` job of `runtime.yml` for a runtime release, once both runtimes of the released
  commit's hashes are published (it fails otherwise): as the assets of the pre-release itself for a pre-release, to test
  with `GLUON_RUNTIME_CATALOG`, and as the assets of `runtime-catalog` for a release. The sequence is the time the job
  runs, so the latest runtime release wins; running the job again for an older release rolls installed apps back to
  its runtimes.
- **Development:** `GLUON_RUNTIME_CATALOG=<file>` makes the app read a local catalog instead, with its signature in
  `<file>.sig`, checked against the embedded key or `GLUON_RUNTIME_CATALOG_KEY`
  ([CONFIGURATION.md](CONFIGURATION.md)). A local catalog is neither cached nor counted for rollback protection. To
  make one: `sign-catalog.sh keygen <seed file>` prints a test public key, then `runtimes-json ... --from-dir <dir>` and
  `GLUON_CATALOG_SIGNING_KEY="$(cat <seed file>)" sign-catalog.sh sign <file>`. The app must still be signed with the
  team that signed the runtimes to install them.

### Packaging details

- Flow: `build-tool.sh`, legal files (`LICENSE`, `LICENSES.md`, and `SOURCE.txt` generated from
  `sbom.cdx.json` plus the packaged commit), `components/app/build-app.sh` (ad hoc by default; with `GLUON_SIGN_IDENTITY`
  or `--sign` every Mach-O of the tool is signed with the identity, a timestamp and the hardened runtime, the launcher
  with `components/app/Launcher.entitlements` and the enabler without entitlements, then the app with
  `Gluon.entitlements`), a D3DMetal/GPTK audit that fails the build, then `hdiutil create`. With an identity the DMG is
  signed too; with `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD` and `APPLE_TEAM_ID` it is notarized (`notarytool --wait`)
  and stapled, and the `.sha256` is computed after stapling (`--no-notarize` skips this; `GLUON_REQUIRE_SIGNING=1` makes
  a missing identity or credentials fatal).
- DMG contents (volume `Gluon <version>`): `Gluon.app`, an `Applications` symlink, `Licenses/` and `Read me first.txt`
  (English and Portuguese). Compression is ULMO (LZMA) by default; there is no Finder layout because that needs a live
  Finder.
- Verification in the script: `hdiutil verify`, a read-only mount, structure (the app, the tool, the legal files), no
  D3DMetal, `codesign --verify --deep --strict`; for a signed build also the Team ID and hardened-runtime flag of the
  app, the launcher and the enabler, that `GluonRuntimeTeamIdentifier` in `Info.plist` is the app's Team ID,
  `stapler validate` and `spctl`. A
  quarantined ad-hoc copy is rejected by `spctl`; that is expected without a Developer ID
  ([ADR 0023](adr/0023-developer-id-signed-and-notarized.md)).

## Testing in Steam

Manual validation of a build inside the real Steam client. These steps modify files under your Steam directory, so run
them yourself.

1. **Build** the tool and at least one runtime: `./scripts/build-tool.sh`, `./scripts/build.sh [--variant=arm64]`.
2. **Register Gluon:**
   - *With the script:* `./scripts/install-steam.sh --dry-run`, then `./scripts/install-steam.sh` (see above).
   - *With the app:* open `Gluon.app` and pick **Install into Steam** or **Try it without changing Steam**; it
     downloads the runtime it needs from the releases.
   - Steam only lists tools for Windows games when the enabler (`lib/libgluon_enabler.dylib` of the tool) enables Steam
     Play, which both options install ([ADR 0028](adr/0028-own-enabler.md)).
3. **DirectX 12 games** need the imported GPTK (above) and the `cx` variant. DirectX 9 and 11 work out of the box; DXVK
   and vkd3d-proton need KosmicKrisp, which is not staged yet ([STATUS.md](STATUS.md)).
4. **Select Gluon:** restart Steam, right-click a game, **Properties**, **Compatibility**, tick **Force the use of a
   specific Steam Play compatibility tool**, choose **Gluon**, then **Play**. The variant is chosen per game in Gluon
   ([CONFIGURATION.md](CONFIGURATION.md) lists the launch-option variables that override it).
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
[RELEASING.md](RELEASING.md)) only asks the user to confirm opening it; an ad-hoc build (the default locally) is
rejected by Gatekeeper until the user chooses Open Anyway. For repeat tests without the dialog:
`xattr -dr com.apple.quarantine /Applications/Gluon.app`.
