# Architecture

Gluon is inspired by NotProton, but it is built on CodeWeavers' public LGPL Wine source (26.3.0) instead of the CrossOver product: only the source tarball is downloaded at build time (pinned by sha256 in `sbom.cdx.json`); no CrossOver binaries are used or shipped.

## Flow
```
Steam.app ──(enabler dylib loaded)──> Steam Play enabled, "Gluon" listed
   │  compatibilitytools.d/gluon_proton/{compatibilitytool.vdf,toolmanifest.vdf}
   ▼
gluon launcher (dist/gluon/gluon, a Python rewrite of Proton's `proton` script)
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
| D3D9 | DXVK → Vulkan | wined3d → OpenGL (DXVK + KosmicKrisp opt-in, planned default) |
| D3D10/11 | DXVK → Vulkan | DXMT → Metal |
| D3D12 | vkd3d-proton → Vulkan | D3DMetal → Metal (user-imported GPTK); vkd3d-proton + KosmicKrisp experimental |
| Fast synchronization | fsync / ntsync (Linux kernel) | msync (Mach semaphores) |
| Steam bridge | lsteamclient + steam_helper | lsteamclient (Proton code via NotProton) + gluon_bridge.exe |
| x86 | native | Rosetta 2 (FEX/ARM64EC planned, M7) |
| Runtime container | Steam Linux Runtime / pressure-vessel | none (dropped) |

**What Gluon reuses from Proton:** the lsteamclient code (Proton commit `164e0cc`, via NotProton), the launcher design (a Python rewrite of the `proton` script with only the verbs Steam uses), the compatibility tool manifest format, and the steam_helper idea (`gluon_bridge.exe` registers a live `ActiveProcess` pid; `steam.exe` itself is not built). **Not reused:** Proton's Wine patches, fsync/esync, the build system and the Steam Linux Runtime.

## Components (reused vs. rewritten)
| Component | Role | Origin |
|---|---|---|
| Wine + winemac.drv | Windows API layer, WoW64 (`--enable-archs=i386,x86_64`) | Reused: CodeWeavers LGPL Wine 26.3.0 (`third_party/wine-cx`, Wine 11.0-based, macOS `%gs` model, native `macdrv_functions` export for DXMT/D3DMetal) |
| Gluon build patch | Registers `dlls/lsteamclient` in `configure`/`configure.ac` (no autoconf needed) and defines a fallback `SONAME_LIBVULKAN` in `win32u/vulkan.c` | `patches/wine-cx/gluon-build.patch` |
| Synchronization | msync (mach semaphores), shipped by the CodeWeavers Wine base; the launcher sets `WINEMSYNC=1` (`GLUON_MSYNC=0` disables) | Reused (CodeWeavers Wine) |
| Steam Linux Runtime, pressure-vessel | Linux-only | Dropped |
| x86 translation | Rosetta 2 (M1–M5 baseline); native ARM64 Wine `arm64ec` + FEX-Emu planned as M7 (`GLUON_ARCH=fex`) for minimal emulation | External |
| DXMT | D3D10/11 → Metal (default D3D10/D3D11) | Reused (release binaries, pinned) |
| DXVK + KosmicKrisp | D3D9/10/11 → Vulkan → Metal (opt-in; D3D9 default once KosmicKrisp ships) | Reused; KosmicKrisp forked/built from Mesa as needed |
| vkd3d-proton + KosmicKrisp | D3D12 → Vulkan, experimental | Reused |
| D3DMetal (GPTK) | Default D3D12; imported by the user via `scripts/import-gptk.sh`, never shipped | User-provided |
| lsteamclient | Steamworks bridge in Wine | Proton code (commit pinned by NotProton's own `fetch.sh`), built locally; `third_party/Proton` is not used by any script |
| gluon_bridge.exe | Registers a live `ActiveProcess` pid for Steamworks (the steam_helper idea; `steam.exe` itself is not built) | Rewritten (`components/steam-shim/gluon_bridge.c`) |
| Overlay shim | Makes the Steam overlay (Shift+Tab, FPS counter) see D3DMetal 4 / HDR frames; loaded by lsteamclient via `NOTPROTON_OVERLAY_SHIM` (set by the launcher) | NotProton `overlay-shim`, built into `lib/libgluon_overlay_shim.dylib` |
| Enabler dylib | Enables Steam Play in macOS Steam.app, registers the "Gluon" tool | Adapted from NotProton `dylib` |
| `gluon` launcher | Python rewrite of Proton's `proton` script: only the verbs Steam uses (`waitforexitandrun`, `run`, `runinprefix`, `getcompatpath`, `getnativepath`), plus prefix setup and backend selection | Rewritten, Proton design |
| Manifests | `compatibilitytool.vdf` (display name "Gluon"), `toolmanifest.vdf` | Rewritten for Gluon |
| Test samples | D3D9/D3D11/D3D12 offscreen readback tests, mingw-w64 | Rewritten (`tests/samples/`) |

## Wine variants
Two Wine bases can be built side by side and selected per game in Steam's compatibility picker. Both use the same `launcher/gluon`; the build writes the variant name into `<dist>/share/gluon/variant` (`cx` or `upstream`; a missing file means `cx`) and the launcher adapts at start-up.

| | Gluon (`cx`, default) | Gluon (Wine 11) (`upstream`) |
|---|---|---|
| Steam tool name / display name | `gluon_proton` / "Gluon" | `gluon_proton_wine11` / "Gluon (Wine 11)" |
| Source | CodeWeavers LGPL 26.3.0 tarball (sha256 pinned, `wine-cx` in `sbom.cdx.json`) in `third_party/wine-cx` | WineHQ release tarball `wine-11.0.tar.xz` (sha256-pinned as `wine-upstream` in `sbom.cdx.json`, tag commit `db11d0f`) extracted into `third_party/wine` |
| Patches | `patches/wine-cx/` | `patches/wine-upstream/`: `register-lsteamclient.patch` (configure entries) and `winemac-dxmt-metal-view.patch` (exports a `macdrv_functions` table for DXMT incl. a no-op `init_display_devices` slot) |
| Build dir / install | `build/wine-cx` -> `dist/gluon` | `build/wine-upstream` -> `dist/gluon-wine11` |
| msync | yes (`WINEMSYNC=1` set by the launcher) | no (launcher does not set it) |
| D3D11 | DXMT | DXMT |
| D3D12 via D3DMetal | yes (macOS `%gs` model) | no: GPTK's PE code calls unix functions directly, which crashes with upstream's `%gs` swapping (see `docs/STATUS.md`). The launcher falls back `GLUON_D3D12=d3dmetal` to vkd3d-proton (if KosmicKrisp is staged) or no D3D12 override, and `GLUON_D3D11=d3dmetal` to DXMT, printing a message on stderr |

`scripts/build.sh --wine=upstream` runs the same `build-gnutls.sh`, `stage-graphics.sh`, `build-steam.sh` and `build-samples.sh` steps, parametrised through the exported `DIST`, `WINE_SRC` and `WINE_BUILD` variables. `scripts/smoke.sh` and `scripts/import-gptk.sh` accept the target dist (`GLUON_DIST=...`, `--dist <dir>`). `scripts/install-steam.sh --with-wine11` links the second tool.

## Backend matrix
| API | Default | Alternatives |
|---|---|---|
| D3D9 | wined3d (until KosmicKrisp is built; pending decision) | DXVK + KosmicKrisp (opt-in via `GLUON_D3D9=dxvk`) |
| D3D10 | DXMT (`d3d10core`) | wined3d |
| D3D11 | DXMT | D3DMetal, DXVK + KosmicKrisp |
| D3D12 | D3DMetal | vkd3d-proton + KosmicKrisp (experimental) |

Selection via `GLUON_D3D9`, `GLUON_D3D11`, `GLUON_D3D12` (values `dxvk`, `dxmt`, `d3dmetal`, `vkd3d`, `wined3d`) or config.

## Where macOS Steam looks for tools
`~/Library/Application Support/Steam/compatibilitytools.d/<tool>/` containing `compatibilitytool.vdf` and `toolmanifest.vdf` (confirmed in NotProton `dylib/feats/compat.c`). Because `Steam.app` ships with macOS Hardened Runtime (`flags=0x10000(runtime)`), `dyld` ignores `DYLD_INSERT_LIBRARIES` on an unmodified bundle; `./scripts/install-steam.sh` supports reversible `Info.plist` + `codesign -f -s -` deployment (with `--uninstall-enabler`), while `./gluon-cli launch-steam` attempts non-modifying injection.

## Build layout
`scripts/build.sh` (default `--wine=cx`) downloads/verifies the CodeWeavers Wine tarball into `build/dl/`, extracts it to `third_party/wine-cx`, applies `patches/wine-cx/*.patch`, builds in `build/wine-cx/` (logs in `build/logs/`) and installs into `dist/gluon/`. Staging moves Wine's own d3d11/d3d10core/dxgi/d3d10/d3d12/d3d12core DLLs to `lib/wined3d/` (the loader searches the dll dir before `WINEDLLPATH`). Dependencies are pinned in `sbom.cdx.json` and git submodules (`scripts/deps.sh`).

## Per-game quirks
The shipped table is `Quirks.table` in `components/launcher/Sources/GluonKit/Quirks.swift`, mirrored by `APP_QUIRKS` in the Python reference `launcher/gluon` (`tests/launcher-parity.sh` keeps them identical), keyed by `SteamAppId` (Proton-style per-app fixes). An entry holds env
defaults (an exported variable wins) and optionally `exe_replace` (`{"redprelauncher.exe": ["bin/x64_dx12/witcher3.exe", ...]}`:
the requested program is replaced by the first existing candidate relative to its directory, extra args are kept, cwd becomes
the new exe's directory, and the swap is logged to `last-run.log`). After the table, `apply_quirks` runs automatic D3D12 detection (`scan_d3d12`/`detect_d3d12`):
the exe directory name, any file or directory named `*dx12*`/`*d3d12*` in the install (5 levels, 30k entries max) or a UE
`Config/*.ini` with `DefaultGraphicsRHI_DX12` marks a D3D12 title and sets `GLUON_D3D11=d3dmetal`. File names only, because
monolithic UE4 exes contain D3D11 and D3D12 strings alike. Results are cached in `~/Library/Caches/gluon/d3d12/<appid>.json`
(keyed on exe path and the mtimes of exe and install root); an exported `GLUON_D3D11` always wins. `ensure_steam_registry()` writes
`HKCU\Software\Valve\Steam` `SteamPath`/`SteamExe` and `HKLM\...\Valve\Steam` `InstallPath` (Z: paths) on every launch. To add a game: add an entry plus a one-line reason comment, copy the
launcher to `dist/gluon*/gluon`, note it in `docs/STATUS.md`. To disable everything, set Steam launch options
`GLUON_NO_QUIRKS=1 %command%`.

## Steam overlay and Steam Cloud
Both depend on how Steam on macOS identifies compatibility tools, so the internal tool id is `gluon_proton` (and `gluon_proton_wine11`) while the names users see stay "Gluon" and "Gluon (Wine 11)". Steam only maps Cloud roots into the prefix for tools whose id contains "proton". The launcher also keeps the prefix profile compatible with Steam's cloud roots (`steamuser` alias, legacy shell folder names), never deleting anything and keeping backups under `<prefix>/gluon-profile-backup/`. The overlay (Shift+Tab, FPS counter) works through the overlay shim (D3DMetal 4 / HDR) and `libgluon_overlay_glfix.dylib` (OpenGL titles); see [CONFIGURATION.md](CONFIGURATION.md) for the opt-outs.

## Graphics backends: requirements
| API | Default | Alternatives | What you need |
|---|---|---|---|
| Direct3D 12 | D3DMetal | vkd3d-proton + KosmicKrisp (experimental) | Import Apple's GPTK (free Apple ID download) |
| Direct3D 10/11 | DXMT | D3DMetal, DXVK + KosmicKrisp | Nothing, included in the build |
| Direct3D 9 | wined3d | DXVK + KosmicKrisp (opt-in) | Nothing, included in the build |
| Vulkan | not enabled yet | KosmicKrisp | Mesa KosmicKrisp and Wine built with the Vulkan loader (see [STATUS.md](STATUS.md)) |

Variables that select backends and tune the launcher are listed in [CONFIGURATION.md](CONFIGURATION.md).

## Performance defaults
Logging is off by default (`WINEDEBUG=-all`), which alone gave a measurable gain on log-heavy Unreal Engine titles. DXMT keeps a persistent per-game shader cache in `~/Library/Caches/gluon/dxmt/<appid>` (the first run compiles shaders and may stutter). msync gave about +19% FPS on Little Nightmares against upstream Wine 11 in one run, with a steadier minimum, and is within noise on the other titles tested. Measure with `scripts/bench.sh`; methodology, A/B tables and rejected ideas are in [PERFORMANCE.md](PERFORMANCE.md).

## Roadmap
- **DXVK + KosmicKrisp** for D3D9/D3D10/D3D11 and Vulkan, which would replace OpenGL for Direct3D 9. Needs Mesa KosmicKrisp and a Wine built with the Vulkan loader.
- **vkd3d-proton as a free D3D12 path** (vkd3d-proton + KosmicKrisp), experimental today and untested for correctness.
- **M7, native ARM64 + FEX-Emu.** An `arm64ec` Wine with FEX and native arm64 DXMT/KosmicKrisp to drop Rosetta 2's cost on game code (`GLUON_ARCH=fex`). Not production-ready yet.
- Developer ID signing and notarization of the app (needs a paid Apple developer account).

The setup app (M6) is delivered; current state lives in [STATUS.md](STATUS.md) and [PROGRESS.md](PROGRESS.md).
