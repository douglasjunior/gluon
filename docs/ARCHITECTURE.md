# Architecture

Gluon is inspired by NotProton, but it is built on CodeWeavers' public LGPL Wine source (26.3.0) instead of the CrossOver product: only the source tarball is downloaded at build time (pinned by sha256 in `deps.lock`); no CrossOver binaries are used or shipped.

## Flow
```
Steam.app ──(enabler dylib loaded)──> Steam Play enabled, "Gluon" listed
   │  compatibilitytools.d/gluon/{compatibilitytool.vdf,toolmanifest.vdf}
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
| lsteamclient | Steamworks bridge in Wine | Proton code (commit pinned as `notproton-lsc` in `deps.lock`, fetched by NotProton's `fetch.sh`), built locally; `third_party/Proton` is not used by any script |
| gluon_bridge.exe | Registers a live `ActiveProcess` pid for Steamworks (the steam_helper idea; `steam.exe` itself is not built) | Rewritten (`components/steam-shim/gluon_bridge.c`) |
| Enabler dylib | Enables Steam Play in macOS Steam.app, registers the "Gluon" tool | Adapted from NotProton `dylib` |
| `gluon` launcher | Python rewrite of Proton's `proton` script: only the verbs Steam uses (`waitforexitandrun`, `run`, `runinprefix`, `getcompatpath`, `getnativepath`), plus prefix setup and backend selection | Rewritten, Proton design |
| Manifests | `compatibilitytool.vdf` (display name "Gluon"), `toolmanifest.vdf` | Rewritten for Gluon |
| Test samples | D3D9/D3D11/D3D12 offscreen readback tests, mingw-w64 | Rewritten (`tests/samples/`) |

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
`scripts/build.sh` downloads/verifies the CodeWeavers Wine tarball into `build/dl/`, extracts it to `third_party/wine-cx`, applies `patches/wine-cx/*.patch`, builds in `build/wine-cx/` (logs in `build/logs/`) and installs into `dist/gluon/`. Staging moves Wine's own d3d11/d3d10core/dxgi/d3d10/d3d12/d3d12core DLLs to `lib/wined3d/` (the loader searches the dll dir before `WINEDLLPATH`). Dependencies are pinned in `deps.lock`.
