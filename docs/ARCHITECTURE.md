# Architecture

The `cx` runtime is built on CodeWeavers' public LGPL Wine source (26.3.0) instead of the CrossOver product: only the
source tarball is downloaded at build time (pinned by sha256 in `sbom.cdx.json`); no CrossOver binaries are used or
shipped ([ADR 0009](adr/0009-codeweavers-lgpl-wine-as-wine-base.md)); the `arm64` runtime is built on WineHQ Wine.
Decisions behind each choice are in [docs/adr](adr/README.md).

## Flow
```
Steam.app ──(enabler dylib loaded)──> Steam Play enabled, "Gluon" listed
   │  compatibilitytools.d/gluon_proton/{compatibilitytool.vdf,toolmanifest.vdf}
   ▼
gluon launcher (tool/gluon, a native Swift rewrite of Proton's `proton` script)
   │  picks the game's runtime, creates/updates WINEPREFIX, picks graphics backend via GLUON_* variables
   ▼
Wine of runtimes/<variant> (winemac.drv; `cx`: x86_64 under Rosetta 2, `arm64`: native with FEX)
   + lsteamclient + gluon_bridge.exe
   ▼
Graphics backend ──> Metal ──> Windows game
```

## Gluon vs. Proton
| Layer | Proton (Linux) | Gluon (macOS) |
|---|---|---|
| Wine | Valve's fork (`ValveSoftware/wine`) | CodeWeavers' LGPL Wine source (26.3.0) |
| Window/display driver | winex11 / winewayland | winemac.drv |
| D3D9 | DXVK → Vulkan | wined3d → OpenGL (DXVK opt-in, parked) |
| D3D10/11 | DXVK → Vulkan | DXMT → Metal |
| D3D12 | vkd3d-proton → Vulkan | D3DMetal → Metal (user-imported GPTK); vkd3d-proton + KosmicKrisp experimental |
| Fast synchronization | fsync / ntsync (Linux kernel) | msync (Mach semaphores) |
| Steam bridge | lsteamclient + steam_helper | lsteamclient (Proton code + Gluon patches) + gluon_bridge.exe |
| x86 | native | Rosetta 2 (`cx`) or FEX inside ARM64EC Wine (`arm64`) |
| Runtime container | Steam Linux Runtime / pressure-vessel | none (dropped) |

**What Gluon reuses from Proton:** the lsteamclient code (Proton commit `164e0cc`, pinned in `sbom.cdx.json` with
Gluon's patches in `patches/lsteamclient/`), the launcher design (a Swift rewrite of the `proton` script with only the
verbs Steam uses), the compatibility tool manifest format, the steam_helper idea (`gluon_bridge.exe` registers a
live `ActiveProcess` pid; `steam.exe` itself is not built) and the Wine loader's handling of Valve's `steamclient.dll`
([ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)). **Not reused:** the rest of
Proton's Wine patches, fsync/esync, the build system and the Steam Linux Runtime.

## Components (reused vs. rewritten)
| Component | Role | Origin |
|---|---|---|
| Wine + winemac.drv | Windows API layer, WoW64 (`--enable-archs=i386,x86_64`) | Reused: CodeWeavers LGPL Wine 26.3.0 (`third_party/wine-cx`, Wine 11.0-based, macOS `%gs` model, native `macdrv_functions` export for DXMT/D3DMetal) |
| Wine patches | Register `dlls/lsteamclient` in `configure`/`configure.ac` (no autoconf needed); define a fallback `SONAME_LIBVULKAN` in `win32u/vulkan.c`; load Valve's `steamclient` DLLs as the modules, with lsteamclient running behind them ([ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)); default `EmulateModeset` in `wine.inf` ([ADR 0045](adr/0045-emulate-display-mode-changes.md)); no crash dialog and the debugger's standard handles ([ADR 0049](adr/0049-no-wine-crash-dialog.md)); the debugger's environment kept whole when `WINEDEBUG` is emptied in it; cut debug messages that do not fit instead of aborting ([ADR 0050](adr/0050-truncate-wine-debug-messages.md)); never force the execute permission on graphics memory ([ADR 0047](adr/0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md)); let vkd3d's HLSL compiler build SM4 code for `half`, accept `SV_ClipDistance`/`SV_CullDistance`, take the offset of `SampleCmp` from the right argument and unroll loops one at a time (a loop in a constant branch hung it), and let `d3dcompiler_33..39` reflect for the Direct3D 10 interface, which games that compile shaders at run time through `d3dx10_33` need | `patches/wine-cx/` (`register-lsteamclient`, `vulkan-loader-name`, `steamclient-native-image`, `emulate-modeset`, `no-crash-dialog`, `debugger-std-handles`, `debugger-environment`, `debug-output-truncate`, `graphics-memory-never-executable`, `vkd3d-hlsl-sm4-half`, `vkd3d-hlsl-sample-cmp-offset`, `vkd3d-hlsl-unroll-one-loop-at-a-time`, `vkd3d-sv-clip-distance`, `d3dcompiler-d3d10-reflection`) |
| x86_64 libraries Wine loads | GnuTLS (schannel TLS) and FreeType (Wine's font engine), with Wine's own fonts ([ADR 0038](adr/0038-ship-freetype-and-wine-fonts.md)) | Reused (pinned archives); built as described in [BUILDING.md](BUILDING.md) |
| GStreamer media backend | GLib, GStreamer with the few plugins Wine's `decodebin` needs, and an LGPL FFmpeg with the decoders games use (MPEG-1/2, WMV, VC-1, H.264, MP2/MP3, WMA, AAC), so `winegstreamer` can play movies; libraries in the runtime's `lib`, plugins in `lib/gstreamer-1.0`, built by `scripts/build-gstreamer.sh`; the launcher points GStreamer at them alone ([ADR 0046](adr/0046-ship-gstreamer-media-backend.md)) | Reused (pinned archives), Proton's approach |
| Synchronization | msync (mach semaphores), shipped by the CodeWeavers Wine base; the launcher sets `WINEMSYNC=1` (`GLUON_MSYNC=0` disables) | Reused (CodeWeavers Wine) |
| Steam Linux Runtime, pressure-vessel | Linux-only | Dropped |
| x86 translation | Rosetta 2 for `cx` ([ADR 0005](adr/0005-rosetta-2-for-x86-translation.md)); FEX-Emu inside ARM64EC Wine for `arm64` ([ADR 0056](adr/0056-native-arm64-variant-with-fex.md)) | External |
| DXMT | D3D10/11 → Metal (default D3D10/D3D11) | Reused from pinned source (`third_party/dxmt`, tag `v0.81`) with Gluon's patches in `patches/dxmt/` ([ADR 0060](adr/0060-build-dxmt-from-source.md), [ADR 0047](adr/0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md)), built by `scripts/build-dxmt.sh` against LLVM 15 (`scripts/build-llvm.sh`) |
| DXVK + KosmicKrisp | D3D9/10/11 → Vulkan → Metal (opt-in; KosmicKrisp is not staged) | Reused; KosmicKrisp forked/built from Mesa as needed |
| vkd3d-proton + KosmicKrisp | D3D12 → Vulkan, experimental | Reused |
| Wine Mono | .NET Framework replacement for managed code and mixed-mode executables; a shared install in `share/wine/mono/` that Wine finds in its data directory, so prefixes never ask to download it: 10.4.1 for `cx` and 11.3.0 for `arm64` ([ADR 0037](adr/0037-ship-wine-mono.md)) | Reused (release archives, pinned as `wine-mono` and `wine-mono-arm64` in `sbom.cdx.json`), staged by `scripts/stage-wine-addons.sh` |
| Wine Gecko | The browser engine behind `mshtml` and `ieframe`, for programs that embed an HTML view; one shared install per architecture in `share/wine/gecko/` of every runtime (32-bit programs use the x86 one), found the same way ([ADR 0043](adr/0043-ship-wine-gecko.md)) | Reused (release archives, pinned as `wine-gecko-x86` and `wine-gecko-x86_64`), staged by `scripts/stage-wine-addons.sh` |
| D3DMetal (GPTK) | Default D3D12; imported by the user via `scripts/import-gptk.sh`, never shipped | User-provided |
| lsteamclient | Steamworks bridge in Wine | Proton code (pinned as `proton-lsteamclient` in `sbom.cdx.json`) with Gluon's patches (`patches/lsteamclient/`), built locally ([ADR 0026](adr/0026-own-lsteamclient-patches.md)) |
| gluon_bridge.exe | Writes the `ActiveProcess` key at every start: a live pid and the Steam client DLLs the launcher chose (the steam_helper idea; `steam.exe` itself is not built), and stays until every process of the game has exited, so a launcher that exits does not end it ([ADR 0054](adr/0054-bridge-stays-until-every-game-process-exits.md)) | Rewritten (`components/steam-shim/gluon_bridge.c`) |
| Overlay shim | Makes the Steam overlay (Shift+Tab, FPS counter) see D3DMetal 4 / HDR frames; loaded by the overlay loader via `GLUON_OVERLAY_SHIM` (set by the launcher) | Gluon `components/overlay-shim` ([ADR 0027](adr/0027-own-overlay-shim.md)), built into `lib/libgluon_overlay_shim.dylib` |
| Overlay loader | Brings Steam's overlay libraries, Gluon's GL fix and the shim into the game's process, with or without Steamworks | Gluon `components/overlay-loader` ([ADR 0051](adr/0051-load-the-overlay-in-the-game-process.md)), built into `lib/libgluon_overlay_loader.dylib` |
| Enabler dylib | Enables Steam Play in macOS Steam.app, registers the "Gluon" tool, serves `CompatManager` WebUI routes | Gluon `components/enabler` ([ADR 0028](adr/0028-own-enabler.md)) with Dobby, built into `lib/libgluon_enabler.dylib` |
| `gluon` launcher | Native Swift rewrite (`components/launcher`) of Proton's `proton` script: only the verbs Steam uses (`waitforexitandrun`, `run`, `runinprefix`, `getcompatpath`, `getnativepath`) and `runprogram`, which only Gluon.app uses to open another program in a game's prefix ([ADR 0069](adr/0069-open-another-program-in-a-games-windows.md)), plus prefix setup and backend selection | Rewritten, Proton design |
| Manifests | `compatibilitytool.vdf` (display name "Gluon"), `toolmanifest.vdf`, in the tool | Rewritten for Gluon |
| Valve's legacycompat files | `Steam.dll`, `steamclient.dll` and `steamclient64.dll`, which games with Steam DRM load and check, and `SteamService.exe`, which reads CEG executables' DRM GUIDs for Steam; never shipped, fetched on the user's Mac | Fetched from Valve ([ADR 0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md), [ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)), see "Valve's legacycompat files" below |
| Test samples | D3D9/D3D11/D3D12 offscreen readback tests, text metrics and media decoding checks, mingw-w64 | Rewritten (`tests/samples/`) |

## Tool and runtimes

Gluon is two layers on the user's Mac, both under `~/Library/Application Support/gluon`
([ADR 0057](adr/0057-downloaded-runtimes-and-per-game-variant.md)):

- `tool/` is the one Steam compatibility tool, `gluon_proton` ("Gluon"): the Swift launcher `gluon`, the manifests, the
  Steam enabler and its anchors. It runs on the Mac side and is the same for every game. `Gluon.app` carries it and
  setup copies it; `scripts/build-tool.sh` builds it into `dist/tool`.
- `runtimes/<variant>/` is one downloaded runtime per Wine variant. `Gluon.app` embeds none: it installs the latest
  runtime of each variant from the signed runtime catalog that CI on `main` publishes
  ([BUILDING.md](BUILDING.md#runtime-catalog)). `scripts/build.sh --variant=<variant>` builds
  `dist/runtimes/<variant>`; a runtime's `share/gluon/variant` names its variant.

| | `cx` (default) | `arm64` |
|---|---|---|
| Wine | CodeWeavers LGPL 26.3.0 tarball (sha256 pinned, `wine-cx` in `sbom.cdx.json`) in `third_party/wine-cx`, patches in `patches/wine-cx/` | WineHQ Wine built for ARM64EC, i386 and aarch64 in `third_party/wine-arm64`, patches in `patches/wine-arm64/` ([ADR 0056](adr/0056-native-arm64-variant-with-fex.md)) |
| x86 translation | Rosetta 2; Wine is x86_64 | FEX-darwin (`patches/fex`) inside Wine; Wine runs natively |
| msync | yes (`WINEMSYNC=1` set by the launcher) | no |
| D3D9 / D3D10-11 | wined3d / DXMT | wined3d / DXMT |
| D3D12 | D3DMetal (user-imported GPTK; macOS `%gs` model, [ADR 0009](adr/0009-codeweavers-lgpl-wine-as-wine-base.md)) | none yet; the launcher falls back as for any backend that cannot run ([CONFIGURATION.md](CONFIGURATION.md)) |
| Build dir | `build/wine-cx` | `build/wine-arm64` |

The variant is a launcher input, not a build option of it: `VariantResolver` picks it per game (the game's own choice in
`games/<appid>.json`, a quirk, the default chosen at setup, then `cx`) and the launcher works on that runtime
([ADR 0057](adr/0057-downloaded-runtimes-and-per-game-variant.md)). What the game requires of its runtime
(`RuntimeRequirement`: nothing, a Direct3D 12 backend, or D3DMetal by name) is decided before the pick
(`D3D12Routing.decide` reads its launch arguments and install, and needs no runtime; only a launch argument makes
Direct3D 12 a requirement), and a pick the user did not make that does not satisfy it (`WineVariant.satisfies`, over
`supportsD3D12` and `supportsD3DMetal`) is replaced by the first runtime that does and runs on this macOS, so the rule
follows the properties when `arm64` gains Direct3D 12. The launcher records what each start of the game decided
(`requirement` and the facts beside it) in the game's file, so that Gluon.app resolves the same runtime for its labels,
menus and programs. `GLUON_RUNTIME_ROOT` forces a runtime directory (`smoke.sh`, `bench.sh`). A game has one prefix per
variant: `compatdata/<appid>/pfx` is the active one, so Steam Cloud keeps working, and the others are parked as
`pfx.<variant>`. `PrefixSlots` swaps them and carries the user's saves along, finishing a swap a stopped launch left
half done. The launcher first boots an unmarked prefix in place and records success before configuring it for the
game ([ADR 0079](adr/0079-require-a-successful-prefix-boot.md)).
While a game runs, the launcher holds `RuntimeLock` (shared) on
its runtime and Gluon.app takes it exclusively to update or remove one, so neither replaces what the other uses. The
GPTK imported by the user lives in `<app support>/gptk` for every runtime.

## Where macOS Steam looks for tools
`~/Library/Application Support/Steam/compatibilitytools.d/<tool>/` containing `compatibilitytool.vdf` and
`toolmanifest.vdf`. Because `Steam.app` ships with macOS Hardened Runtime (`flags=0x10000(runtime)`), `dyld` ignores
`DYLD_INSERT_LIBRARIES` on an unmodified bundle; `./scripts/install-steam.sh` supports reversible `Info.plist` +
`codesign -f -s -` deployment (undone by `gluon-setup uninstall`, which changes and re-signs `Steam.app` only while it
still holds Gluon's injection or enabler), while Gluon.app's "Open Steam in compatibility mode" attempts non-modifying
injection.

## Source layout
The Swift packages and scripts are layered ([ADR 0024](adr/0024-layered-source-layout.md)):

| Path | Layers |
|---|---|
| `components/launcher/Sources/GluonKit` | `Launch/` (verbs, orchestration, `wine` command line), `Environment/` (env pipeline, backend selection, DLL routing, quirks, `GameState`), `Prefix/`, `Steam/`, `Detection/` (D3D12, Direct3D generations), `Support/` (filesystem, spawning, env keys, hashing) |
| `components/app/Sources/GluonCore` | `Domain/` (state, models, VDF, job plan, Valve's client manifest), `System/`, `Steam/`, `GPTK/`, `LegacyCompat/` (the fetch from Valve), `CLI/` |
| `components/app/Sources/Gluon` | `App/`, `Model/` (view model, one extension per screen area), `Views/Screens/`, `Views/Components/`, `Theme/` |
| `components/{enabler,overlay-shim,overlay-glfix,overlay-loader,lsteamclient,steam-shim}` | Native C and Objective-C components, each built by its own `Makefile` ([BUILDING.md](BUILDING.md#native-and-swift-tests)) |
| `scripts/` | one entry point per task, shared helpers in `scripts/lib/common.sh` (not used by the three scripts copied into the runtime) |

Pure decisions (what to set, which backend, which quirk) are separate from side effects (filesystem, Wine, Steam) so
they are unit-tested.

## Build layout
`scripts/build.sh --variant=cx` (the default) downloads/verifies the CodeWeavers Wine tarball into `build/dl/`, extracts
it to `third_party/wine-cx`, applies `patches/wine-cx/*.patch`, builds in `build/wine-cx/` (logs in `build/logs/`) and
installs into `dist/runtimes/cx/`; `--variant=arm64` does the same for `arm64` (and builds FEX). Staging moves the
Wine DLLs a backend replaces (d3d11, d3d10core, dxgi, d3d12, d3d12core) to
`lib/wined3d/` (the loader searches the dll dir before `WINEDLLPATH`); backend-agnostic ones such as d3d10 and
d3d10_1 stay in `lib/wine/`. Dependencies are pinned in `sbom.cdx.json` and git submodules
(`scripts/deps.sh`).

## Per-game quirks

The table is `Quirks.table` in `components/launcher/Sources/GluonKit/Environment/Quirks.swift`, keyed by Steam app id.
An entry can hold:

- environment defaults (an exported variable wins);
- `exe_replace`: the requested program is replaced by the first existing candidate relative to its directory, extra args
  are kept, the working directory becomes the new exe's, and the swap is a notice at the top of `last-run.log`;
- a runtime variant;
- on the `arm64` variant, FEX options for single programs of the game, written as FEX app configs under
  `~/Library/Caches/gluon/fex/<appid>/`, which `FEX_APP_CONFIG_LOCATION` names
  ([ADR 0066](adr/0066-per-program-fex-options-from-quirks.md));
- `arguments`: switches appended to the game's command line by `waitforexitandrun` only, each skipped when the user's
  launch arguments already carry it in any case, and noted in the log;
- `tips`: what only the user can do for the game ([CONFIGURATION.md](CONFIGURATION.md#per-game-tips)).

The table owns nothing else. After it, `D3D12Routing`
(a separate launch step) runs automatic D3D12 detection (`D3D12Detector.finding`) when `GLUON_D3D11` is still unset and
sets it to `d3dmetal` for D3D12 titles; its outcome (`notRouted`, `routed(finding)`, or `preset` when `GLUON_D3D11`
already names D3DMetal) gives the game's `RuntimeRequirement` (a finding from a launch argument requires Direct3D 12,
one from the install's files nothing), which the runtime choice and the failed-run offer take. The game's own arguments
decide first and the install's file names otherwise ([ADR 0041](adr/0041-d3d12-from-the-game-command-line.md)). What
runs beside the game for it, a program of its Windows ([ADR 0069](adr/0069-open-another-program-in-a-games-windows.md))
and Steam's install script evaluator ([ADR 0072](adr/0072-run-steams-install-script-evaluator-from-gluons-copy.md)),
follows what the game's last start recorded (`D3D12Routing.follow`).
`GLUON_NO_QUIRKS=1` is the one switch for the table, the routing and the lower DirectX state.
`SteamRegistry.ensureSteamPath` writes `HKCU\Software\Valve\Steam` `SteamPath`/`SteamExe` and `HKLM\...\Valve\Steam`
`InstallPath` only when missing or different in `user.reg`. Why and how:
[ADR 0012](adr/0012-per-game-quirks-and-automatic-d3d12-detection.md) and
[ADR 0041](adr/0041-d3d12-from-the-game-command-line.md); adding a quirk:
[CONTRIBUTING.md](../CONTRIBUTING.md#adding-a-per-game-quirk); disable with `/usr/bin/env GLUON_NO_QUIRKS=1 %command%`.

## Valve's legacycompat files
`LegacyCompatFetcher` (setup side, never the launcher) stores Valve's `Steam.dll`, `steamclient.dll`,
`steamclient64.dll` and `SteamService.exe` in Gluon's app-support folder. The enabler's `ceg_extract` runs
`SteamService.exe` from there for Steam's CEG step. `LegacyCompat.place` (launcher, `PrefixSetup`) copies `Steam.dll` to
the root of the Steam library that holds the game and records what it wrote; uninstall removes exactly those files.
`PrefixSetup.placeSteamClients` keeps the steamclient DLLs in the prefix's Steam folder, unrecorded because the prefix
is Gluon's own, and the launcher tells `gluon_bridge.exe` which DLLs `ActiveProcess` names. A failed placement is a
`gluon:` notice and the launch goes on. Why:
[ADR 0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md),
[ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md),
[ADR 0055](adr/0055-run-steams-ceg-steps-like-steam-for-linux.md); folders, record and commands:
[CONFIGURATION.md](CONFIGURATION.md#valves-legacycompat-files).

## Lower DirectX path
`DirectXDetector` finds the Direct3D generations a game executable names, and `GameState` (`GluonKit`, the one reader
and writer of `games/<appid>.json` for the launcher and Gluon.app) keeps them. When the user chose the lower path in
Gluon.app, `EnvBuilder` hides the highest generation's DLLs through `WINEDLLOVERRIDES` (`LowerDirectX`) and the game
falls back by itself. After a game closes early, `RunSuggestionPolicy` picks one remedy (this path, else the other
Wine variant) and `RunSuggestionRecorder` records it as `pendingSuggestion` and runs `open -g` on Gluon.app, which shows
a dialog (`RunSuggestionPresenter`); Home has the option on each game's
card. Why: [ADR 0048](adr/0048-directx-fallback-for-multi-api-games.md); the file, the keys and the thresholds:
[CONFIGURATION.md](CONFIGURATION.md#lower-directx-for-a-game).

## Game drive
Every launch makes `S:` in the prefix (`dosdevices/s:`) the folder that holds the game's Steam library, as Proton does,
so a game in a deep install path runs from `S:\steamapps\common\...` and not from `Z:\Users\...`: `GameDrive`, called
by `PrefixSetup.prepare` ([ADR 0053](adr/0053-game-drive-s-like-proton.md)). `GameLibrary` finds that library from
`STEAM_COMPAT_INSTALL_PATH` and checks it, for the drive and for `LegacyCompat.place`.

## Steam overlay and Steam Cloud
The internal tool id is `gluon_proton` so Steam maps Cloud roots into the prefix
([ADR 0013](adr/0013-internal-tool-id-gluon-proton.md)); the launcher keeps the prefix profile compatible with those
roots, never deleting anything and keeping backups under `<prefix>/gluon-profile-backup/`
([ADR 0014](adr/0014-prefix-profile-layout-and-steam-registry-keys.md)). The overlay (Shift+Tab, FPS counter) works
through `libgluon_overlay_shim.dylib` and `libgluon_overlay_glfix.dylib` ([ADR 0027](adr/0027-own-overlay-shim.md)).
Steam hands its overlay libraries to the compatibility tool, and the overlay loader brings them into the game's
process, so a game without Steamworks gets the overlay too ([ADR 0051](adr/0051-load-the-overlay-in-the-game-process.md);
the steps are in [the spec](../.agents/skills/overlay-shim/references/overlay.md#overlay-loading)).
Opt-outs are in [CONFIGURATION.md](CONFIGURATION.md).

## Graphics backends

Why each API has its own backend: [ADR 0006](adr/0006-graphics-backend-per-direct3d-api.md). Selection via `GLUON_D3D9`,
`GLUON_D3D11`, `GLUON_D3D12` (values `dxvk`, `dxmt`, `d3dmetal`, `vkd3d`, `wined3d`), the Settings window or
`settings.json`.

| API | Default | Alternatives | What you need |
|---|---|---|---|
| Direct3D 12 | D3DMetal | vkd3d-proton + KosmicKrisp (experimental) | Import Apple's GPTK ([ADR 0032](adr/0032-gptk-import-only-no-redistribution.md)) |
| Direct3D 10/11 | DXMT | D3DMetal, DXVK + KosmicKrisp | Nothing, included in the build |
| Direct3D 9 | wined3d | DXVK + KosmicKrisp (opt-in) | Nothing, included in the build |
| Vulkan | not enabled yet | KosmicKrisp | Mesa KosmicKrisp and Wine built with the Vulkan loader (see [STATUS.md](STATUS.md)) |

D3DMetal ships 64-bit DLLs only. When D3D10/11 uses it, the DLL path lists the GPTK before DXMT, so each process gets
what exists for its architecture: 64-bit ones D3DMetal, 32-bit ones DXMT
([ADR 0042](adr/0042-gptk-routing-falls-back-to-dxmt-for-32-bit-processes.md)).

Variables that select backends and tune the launcher are listed in [CONFIGURATION.md](CONFIGURATION.md).

## Performance defaults
Logging is off by default (`WINEDEBUG=-all`), DXMT keeps a persistent per-game shader cache in
`~/Library/Caches/gluon/dxmt/<appid>` (the first run compiles shaders and may stutter), and msync is on
([ADR 0010](adr/0010-msync-on-by-default.md)). Measurements and method: [PERFORMANCE.md](PERFORMANCE.md).

## Roadmap
Current state, known issues and the backlog (DXVK/KosmicKrisp, a free D3D12 path, native arm64 + FEX, notarization) are
in [STATUS.md](STATUS.md).
