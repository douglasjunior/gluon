# Architecture

Gluon is built on CodeWeavers' public LGPL Wine source (26.3.0) instead of the CrossOver product: only the source
tarball is downloaded at build time (pinned by sha256 in `sbom.cdx.json`); no CrossOver binaries are used or shipped
([ADR 0009](adr/0009-codeweavers-lgpl-wine-as-wine-base.md)). Decisions behind each choice are in
[docs/adr](adr/README.md).

## Flow
```
Steam.app ──(enabler dylib loaded)──> Steam Play enabled, "Gluon" listed
   │  compatibilitytools.d/gluon_proton/{compatibilitytool.vdf,toolmanifest.vdf}
   ▼
gluon launcher (dist/gluon/gluon, a native Swift rewrite of Proton's `proton` script)
   │  creates/updates WINEPREFIX, picks graphics backend via GLUON_* variables
   ▼
Wine (winemac.drv, x86_64 under Rosetta 2; FEX optional) + lsteamclient + gluon_bridge.exe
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
| x86 | native | Rosetta 2 (FEX/ARM64EC on the roadmap) |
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
| Wine patches | Register `dlls/lsteamclient` in `configure`/`configure.ac` (no autoconf needed); define a fallback `SONAME_LIBVULKAN` in `win32u/vulkan.c`; load Valve's `steamclient` DLLs as the modules, with lsteamclient running behind them ([ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)); default `EmulateModeset` in `wine.inf` ([ADR 0045](adr/0045-emulate-display-mode-changes.md)); no crash dialog and the debugger's standard handles ([ADR 0049](adr/0049-no-wine-crash-dialog.md)); the debugger's environment kept whole when `WINEDEBUG` is emptied in it; cut debug messages that do not fit instead of aborting ([ADR 0050](adr/0050-truncate-wine-debug-messages.md)) | `patches/wine-cx/` (`register-lsteamclient`, `vulkan-loader-name`, `steamclient-native-image`, `emulate-modeset`, `no-crash-dialog`, `debugger-std-handles`, `debugger-environment`, `debug-output-truncate`) |
| x86_64 libraries Wine loads | GnuTLS (schannel TLS) and FreeType (Wine's font engine), with Wine's own fonts ([ADR 0038](adr/0038-ship-freetype-and-wine-fonts.md)) | Reused (pinned archives); built as described in [BUILDING.md](BUILDING.md) |
| GStreamer media backend | GLib, GStreamer with the few plugins Wine's `decodebin` needs, and an LGPL FFmpeg with the decoders games use (MPEG-1/2, WMV, VC-1, H.264, MP2/MP3, WMA, AAC), so `winegstreamer` can play movies; libraries in `dist/gluon/lib`, plugins in `dist/gluon/lib/gstreamer-1.0`, built by `scripts/build-gstreamer.sh`; the launcher points GStreamer at them alone ([ADR 0046](adr/0046-ship-gstreamer-media-backend.md)) | Reused (pinned archives), Proton's approach |
| Synchronization | msync (mach semaphores), shipped by the CodeWeavers Wine base; the launcher sets `WINEMSYNC=1` (`GLUON_MSYNC=0` disables) | Reused (CodeWeavers Wine) |
| Steam Linux Runtime, pressure-vessel | Linux-only | Dropped |
| x86 translation | Rosetta 2 ([ADR 0005](adr/0005-rosetta-2-for-x86-translation.md)); native ARM64 Wine `arm64ec` + FEX-Emu is on the roadmap (`GLUON_ARCH=fex`) | External |
| DXMT | D3D10/11 → Metal (default D3D10/D3D11) | Reused (release binaries, pinned) |
| DXVK + KosmicKrisp | D3D9/10/11 → Vulkan → Metal (opt-in; KosmicKrisp is not staged) | Reused; KosmicKrisp forked/built from Mesa as needed |
| vkd3d-proton + KosmicKrisp | D3D12 → Vulkan, experimental | Reused |
| Wine Mono | .NET Framework replacement for managed code and mixed-mode executables; a shared install in `share/wine/mono/` that Wine finds in its data directory, so prefixes never ask to download it ([ADR 0037](adr/0037-ship-wine-mono.md)) | Reused (release archive, pinned as `wine-mono` in `sbom.cdx.json`), staged by `scripts/stage-wine-addons.sh` |
| Wine Gecko | The browser engine behind `mshtml` and `ieframe`, for programs that embed an HTML view; one shared install per architecture in `share/wine/gecko/` (32-bit programs use the x86 one), found the same way ([ADR 0043](adr/0043-ship-wine-gecko.md)) | Reused (release archives, pinned as `wine-gecko-x86` and `wine-gecko-x86_64`), staged by `scripts/stage-wine-addons.sh` |
| D3DMetal (GPTK) | Default D3D12; imported by the user via `scripts/import-gptk.sh`, never shipped | User-provided |
| lsteamclient | Steamworks bridge in Wine | Proton code (pinned as `proton-lsteamclient` in `sbom.cdx.json`) with Gluon's patches (`patches/lsteamclient/`), built locally ([ADR 0026](adr/0026-own-lsteamclient-patches.md)) |
| gluon_bridge.exe | Writes the `ActiveProcess` key at every start: a live pid and the Steam client DLLs the launcher chose (the steam_helper idea; `steam.exe` itself is not built), and stays until every process of the game has exited, so a launcher that exits does not end it ([ADR 0054](adr/0054-bridge-stays-until-every-game-process-exits.md)) | Rewritten (`components/steam-shim/gluon_bridge.c`) |
| Overlay shim | Makes the Steam overlay (Shift+Tab, FPS counter) see D3DMetal 4 / HDR frames; loaded by the overlay loader via `GLUON_OVERLAY_SHIM` (set by the launcher) | Gluon `components/overlay-shim` ([ADR 0027](adr/0027-own-overlay-shim.md)), built into `lib/libgluon_overlay_shim.dylib` |
| Overlay loader | Brings Steam's overlay libraries, Gluon's GL fix and the shim into the game's process, with or without Steamworks | Gluon `components/overlay-loader` ([ADR 0051](adr/0051-load-the-overlay-in-the-game-process.md)), built into `lib/libgluon_overlay_loader.dylib` |
| Enabler dylib | Enables Steam Play in macOS Steam.app, registers the "Gluon" tool, serves `CompatManager` WebUI routes | Gluon `components/enabler` ([ADR 0028](adr/0028-own-enabler.md)) with Dobby, built into `lib/libgluon_enabler.dylib` |
| `gluon` launcher | Native Swift rewrite (`components/launcher`) of Proton's `proton` script: only the verbs Steam uses (`waitforexitandrun`, `run`, `runinprefix`, `getcompatpath`, `getnativepath`), plus prefix setup and backend selection | Rewritten, Proton design |
| Manifests | `compatibilitytool.vdf` (display name "Gluon"), `toolmanifest.vdf` | Rewritten for Gluon |
| Valve's legacycompat files | `Steam.dll`, `steamclient.dll` and `steamclient64.dll`, which games with Steam DRM load and check, and `SteamService.exe`, which reads CEG executables' DRM GUIDs for Steam; never shipped, fetched on the user's Mac | Fetched from Valve ([ADR 0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md), [ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)), see "Valve's legacycompat files" below |
| Test samples | D3D9/D3D11/D3D12 offscreen readback tests, text metrics and media decoding checks, mingw-w64 | Rewritten (`tests/samples/`) |

## Wine variants
Two Wine bases can be built side by side and selected per game in Steam's compatibility picker. Both use the same Swift
launcher (`components/launcher`); the build writes the variant name into `<dist>/share/gluon/variant` (`cx` or
`upstream`; a missing file means `cx`) and the launcher adapts at start-up.

| | Gluon (`cx`, default) | Gluon (Wine 11) (`upstream`) |
|---|---|---|
| Steam tool name / display name | `gluon_proton` / "Gluon" | `gluon_proton_wine11` / "Gluon (Wine 11)" |
| Source | CodeWeavers LGPL 26.3.0 tarball (sha256 pinned, `wine-cx` in `sbom.cdx.json`) in `third_party/wine-cx` | WineHQ release tarball `wine-11.0.tar.xz` (sha256-pinned as `wine-upstream` in `sbom.cdx.json`, tag commit `db11d0f`) extracted into `third_party/wine` |
| Patches | `patches/wine-cx/` | `patches/wine-upstream/`: `register-lsteamclient.patch` (configure entries), `steamclient-native-image.patch`, `emulate-modeset.patch`, `no-crash-dialog.patch`, `debugger-std-handles.patch`, `debugger-environment.patch` and `debug-output-truncate.patch` (the same as the CodeWeavers variant) and `winemac-dxmt-metal-view.patch` (exports a `macdrv_functions` table for DXMT incl. a no-op `init_display_devices` slot) |
| Build dir / install | `build/wine-cx` -> `dist/gluon` | `build/wine-upstream` -> `dist/gluon-wine11` |
| msync | yes (`WINEMSYNC=1` set by the launcher) | no (launcher does not set it) |
| D3D11 | DXMT | DXMT |
| D3D12 via D3DMetal | yes (macOS `%gs` model) | no: GPTK's PE code calls unix functions directly, which crashes with upstream's `%gs` swapping ([ADR 0009](adr/0009-codeweavers-lgpl-wine-as-wine-base.md)). The launcher falls back as for any backend that cannot run ([CONFIGURATION.md](CONFIGURATION.md)) |

`scripts/build.sh --wine=upstream` runs the same `build-wine-libs.sh`, `stage-graphics.sh`, `stage-wine-addons.sh`,
`build-steam.sh` and `build-samples.sh` steps, parametrised through the exported `DIST`, `WINE_SRC` and `WINE_BUILD`
variables.
`scripts/smoke.sh` and `scripts/import-gptk.sh` accept the target dist (`GLUON_DIST=...`, `--dist <dir>`).
`scripts/install-steam.sh --with-wine11` links the second tool.

## Where macOS Steam looks for tools
`~/Library/Application Support/Steam/compatibilitytools.d/<tool>/` containing `compatibilitytool.vdf` and
`toolmanifest.vdf`. Because `Steam.app` ships with macOS Hardened Runtime (`flags=0x10000(runtime)`), `dyld` ignores
`DYLD_INSERT_LIBRARIES` on an unmodified bundle; `./scripts/install-steam.sh` supports reversible `Info.plist` +
`codesign -f -s -` deployment (with `--uninstall-enabler`), while Gluon.app's "Open Steam in compatibility mode"
attempts non-modifying injection.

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
`scripts/build.sh` (default `--wine=cx`) downloads/verifies the CodeWeavers Wine tarball into `build/dl/`, extracts it
to `third_party/wine-cx`, applies `patches/wine-cx/*.patch`, builds in `build/wine-cx/` (logs in `build/logs/`) and
installs into `dist/gluon/`. Staging moves the Wine DLLs a backend replaces (d3d11, d3d10core, dxgi, d3d12, d3d12core) to
`lib/wined3d/` (the loader searches the dll dir before `WINEDLLPATH`); backend-agnostic ones such as d3d10 and
d3d10_1 stay in `lib/wine/`. Dependencies are pinned in `sbom.cdx.json` and git submodules
(`scripts/deps.sh`).

## Per-game quirks
The table is `Quirks.table` in `components/launcher/Sources/GluonKit/Environment/Quirks.swift`, keyed by Steam app id:
environment defaults (an exported variable wins) and optionally `exe_replace` (the requested program is replaced by the
first existing candidate relative to its directory, extra args are kept, cwd becomes the new exe's directory, and the
swap is a notice at the top of `last-run.log`). The table owns nothing else. After it, `D3D12Routing` (a separate
launch step) runs automatic D3D12 detection (`D3D12Detector.reason`) when `GLUON_D3D11` is still unset and sets it to
`d3dmetal` for D3D12 titles; its outcome (`notRouted` or `routed(reason:)`) is what the failed-run offer reads as an
other cause. The game's own arguments decide first and the install's file names otherwise
([ADR 0041](adr/0041-d3d12-from-the-game-command-line.md)). `GLUON_NO_QUIRKS=1` is the one switch for the table, the routing and the
lower DirectX state.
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
falls back by itself. After a game with a lower path closes early, `FailedRunSuggestion` records a pending suggestion
and runs `open -g` on Gluon.app, which shows a dialog (`DirectXOfferPresenter`); Home has the option on each game's
card. Why: [ADR 0048](adr/0048-directx-fallback-for-multi-api-games.md); the file, the keys and the thresholds:
[CONFIGURATION.md](CONFIGURATION.md#lower-directx-for-a-game).

## Steam overlay and Steam Cloud
The internal tool id is `gluon_proton` so Steam maps Cloud roots into the prefix
([ADR 0013](adr/0013-internal-tool-id-gluon-proton.md)); the launcher keeps the prefix profile compatible with those
roots, never deleting anything and keeping backups under `<prefix>/gluon-profile-backup/`
([ADR 0014](adr/0014-prefix-profile-layout-and-steam-registry-keys.md)). The overlay (Shift+Tab, FPS counter) works
through `libgluon_overlay_shim.dylib` and `libgluon_overlay_glfix.dylib` ([ADR 0027](adr/0027-own-overlay-shim.md)).
Steam hands its overlay libraries to the compatibility tool, and the overlay loader brings them into the game's
process, so a game without Steamworks gets the overlay too ([ADR 0051](adr/0051-load-the-overlay-in-the-game-process.md);
the steps are in [the spec](STEAM-INTEGRATION-SPEC.md#overlay-loading)).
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
