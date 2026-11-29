# Gluon

Gluon is an open-source compatibility tool that runs single-player Windows games on Apple Silicon
Macs. It appears as "Gluon" in the compatibility tool picker of the native macOS Steam client.
It is inspired by NotProton and built on CodeWeavers' public LGPL Wine source (downloaded and verified at build time; no CrossOver product binaries are used).

## What you need for each graphics API
| Graphics API | Backend in Gluon | What you need |
|---|---|---|
| **DirectX 12** *(high priority — most modern games)* | **D3DMetal** (default) or vkd3d-proton (experimental) | **Import Apple GPTK** via `./scripts/import-gptk.sh --open` and `./scripts/import-gptk.sh <dmg>` (free Apple ID download; never bundled) |
| **DirectX 11** | **DXMT** (default) | Included in `./scripts/build.sh` (100% open-source, works out of the box) |
| **DirectX 9 / 10** | **DXVK + KosmicKrisp** (default) or `wined3d` fallback | DXVK is included; KosmicKrisp requires building Mesa + Vulkan-Loader (see `docs/STATUS.md`) |
| **Vulkan** | **KosmicKrisp** | Requires Mesa KosmicKrisp + Wine built with Vulkan-Loader (see `docs/STATUS.md`) |

## Quick start
Use the interactive CLI so you do not need to memorize individual scripts:
```bash
./gluon-cli                                    # interactive menu (setup, build, smoke, GPTK, Steam)
./gluon-cli setup                              # step-by-step guided setup wizard
```
Or run individual commands directly:
```bash
./scripts/build.sh                             # builds Wine (CodeWeavers LGPL source 26.3.0), DXMT, enabler, lsteamclient into dist/gluon/
./scripts/smoke.sh                             # prints PASS/FAIL/SKIP per backend
./scripts/build.sh --wine=upstream             # optional: upstream Wine 11 variant into dist/gluon-wine11
./scripts/import-gptk.sh --open                # opens Apple's GPTK download page (for DirectX 12)
./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg
./scripts/install-steam.sh --dry-run           # preview Steam registration (run without --dry-run to apply)
```
Prerequisites: Xcode Command Line Tools, Rosetta 2, `mingw-w64`, `bison`, `flex`, `pkg-config`, `cmake`, `meson`, `ninja`.
Build scripts never install host packages automatically; they stop and tell you what is missing.

## Wine variants: "Gluon" and "Gluon (Wine 11)"
| Steam tool | Wine base | Build | Notes |
|---|---|---|---|
| **Gluon** (default) | CodeWeavers LGPL Wine 26.3.0 | `./scripts/build.sh` -> `dist/gluon` | msync, D3D11 via DXMT, D3D12 via D3DMetal (after GPTK import) |
| **Gluon (Wine 11)** (optional) | upstream WineHQ `wine-11.0` + `patches/wine-upstream/` | `./scripts/build.sh --wine=upstream` -> `dist/gluon-wine11` | D3D9/D3D11 (DXMT); no msync; **no D3DMetal / DirectX 12 via GPTK** (falls back to vkd3d-proton or nothing, with a message on stderr) |

Pick the variant per game: in Steam, right-click the game -> **Properties** -> **Compatibility** -> force a compatibility tool -> **Gluon** or **Gluon (Wine 11)**.
To make the second entry appear, register it once: `./scripts/install-steam.sh --with-wine11` (undo with `--uninstall-wine11`; internal tool ids are `gluon_proton` / `gluon_proton_wine11` so Steam Cloud works, display names stay "Gluon"; `--set-default` also makes Gluon the Steam Play default, with Steam quit). Test it without Steam: `GLUON_DIST=dist/gluon-wine11 ./scripts/smoke.sh`.

## Backend selection
| Variable | Values | Default |
|---|---|---|
| `GLUON_D3D9` | `dxvk`, `wined3d` | `dxvk` |
| `GLUON_D3D11` | `dxmt`, `dxvk`, `d3dmetal`, `wined3d` | `dxmt` |
| `GLUON_D3D12` | `d3dmetal`, `vkd3d` | `d3dmetal` (falls back to `vkd3d` if GPTK is not imported) |
| `GLUON_ARCH` | `rosetta`, `fex` | `rosetta` |
| `GLUON_MSYNC` | `0` disables msync (default `1`; only used by the default "Gluon" variant) | `1` |

## Documentation
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — components and flow
- [docs/LICENSES.md](docs/LICENSES.md) — licenses and redistribution rules
- [docs/STATUS.md](docs/STATUS.md) — milestone state, diagnoses, user actions
- [docs/TESTING-STEAM.md](docs/TESTING-STEAM.md) — Steam setup & manual validation (M5)
- [docs/PROGRESS.md](docs/PROGRESS.md) — agent handoff log

Gluon is licensed under GPL-3.0-or-later. D3DMetal (Game Porting Toolkit) is never redistributed.
