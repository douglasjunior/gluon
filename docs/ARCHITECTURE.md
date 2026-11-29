# Architecture

Gluon is inspired by NotProton, but it is built on upstream Wine instead of CrossOver.

## Flow
```
Steam.app ──(enabler dylib loaded)──> Steam Play enabled, "Gluon" listed
   │  compatibilitytools.d/gluon/{compatibilitytool.vdf,toolmanifest.vdf}
   ▼
gluon launcher (dist/gluon/gluon, adapted from Proton's `proton` script)
   │  creates/updates WINEPREFIX, picks graphics backend via GLUON_* variables
   ▼
Wine (winemac.drv, x86_64 under Rosetta 2; FEX optional) + lsteamclient + steam-shim
   ▼
Graphics backend ──> Metal ──> Windows game
```

## Components (reused vs. rewritten)
| Component | Role | Origin |
|---|---|---|
| Wine + winemac.drv | Windows API layer, WoW64 (`--enable-archs=i386,x86_64`) | Reused (upstream wine-11.0) |
| Portable Proton patches | Compatibility fixes without Linux dependencies | Reused/rebased in `patches/wine/` |
| Synchronization | Proton's fsync/esync need Linux futex; replacement is msync-style (mach semaphores/ulock). Fallback: Wine default sync, documented in STATUS.md | Rewrite / fallback |
| Steam Linux Runtime, pressure-vessel | Linux-only | Dropped |
| x86 translation | Rosetta 2 (M1–M5 baseline); native ARM64 Wine `arm64ec` + FEX-Emu planned as M7 (`GLUON_ARCH=fex`) for minimal emulation | External |
| DXMT | D3D10/11 → Metal (default D3D10/D3D11) | Reused (release binaries, pinned) |
| DXVK + KosmicKrisp | D3D9/10/11 → Vulkan → Metal (opt-in; D3D9 default once KosmicKrisp ships) | Reused; KosmicKrisp forked/built from Mesa as needed |
| vkd3d-proton + KosmicKrisp | D3D12 → Vulkan, experimental | Reused |
| D3DMetal (GPTK) | Default D3D12; imported by the user via `scripts/import-gptk.sh`, never shipped | User-provided |
| lsteamclient | Steamworks bridge in Wine | From NotProton/Proton, built locally |
| steam-shim | steam.exe replacement (steam_helper port) | From NotProton |
| Enabler dylib | Enables Steam Play in macOS Steam.app, registers the "Gluon" tool | Adapted from NotProton `dylib` |
| `gluon` launcher | Handles `waitforexitandrun`, `run`, etc. | Adapted from Proton `proton` |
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
`scripts/build.sh` → `build/` (logs in `build/logs/`) → `dist/gluon/`. Dependencies are pinned in `deps.lock`.
