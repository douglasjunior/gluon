# Licenses

## Gluon itself
**GPL-3.0-or-later** (see `LICENSE`). Reason: the enabler is derived from NotProton, whose core is GPLv3.
GPLv3 is compatible with the other components below (LGPL-2.1-or-later, MIT, zlib, BSD-3-Clause).
Components are shipped as separate binaries, so their own licenses continue to apply to them.

## Components
| Component | License | Redistribute in `dist/gluon/`? |
|---|---|---|
| Wine (incl. winemac.drv) | LGPL-2.1-or-later | Yes (source and patches published in this repo/`deps.lock`) |
| Proton launcher script, patches | BSD-3-Clause (Valve) | Yes, with notice (adapted as the `gluon` launcher) |
| lsteamclient (from Proton, via NotProton) | Steamworks SDK License (Valve) | **No** — fetched and built locally from Valve's source by the user (`deps.lock`); not committed |
| steam-shim (from NotProton / Proton 9 steam_helper) | BSD-3-Clause; compiles against Steamworks SDK headers (SDK License) | Source adaptation yes; SDK headers fetched locally, not committed |
| Enabler (NotProton `dylib`) | GPL-3.0 (NotProton), uses Dobby (Apache-2.0) and cJSON (MIT) | Yes, GPL-3.0 |
| DXMT | LGPL-2.1-or-later (CodeWeavers) | Yes |
| DXVK | zlib | Yes |
| vkd3d-proton | LGPL-2.1-or-later | Yes |
| KosmicKrisp / Mesa | MIT | Yes |
| FEX-Emu (optional) | MIT | Not bundled; user-provided |
| Rosetta 2 | Apple, proprietary | Not bundled; installed by macOS |
| MoltenVK-free Vulkan loader (Khronos) | Apache-2.0 | Yes |
| nettle 3.10.1 (GnuTLS dependency) | LGPL-3.0-or-later / GPL-2.0-or-later (dual) | Yes, as dylibs (`libnettle`, `libhogweed`) in `dist/gluon/lib` |
| GnuTLS 3.8.9 (Wine schannel TLS) | LGPL-2.1-or-later | Yes, as dylib (`libgnutls`) in `dist/gluon/lib` |
| FreeType | FTL / GPLv2 | Yes |
| Game Porting Toolkit / D3DMetal | Apple, proprietary | **Never.** User imports with `scripts/import-gptk.sh` using their own Apple ID download |
| Steam client | Valve, proprietary | Never |

## Rules
- No proprietary binary may be committed (guarded by `.gitignore`; verify with `git ls-files | grep -Ei 'd3dmetal|crossover'`).
- NotProton's repository mixes licenses; see its `NOTICE`. Only the parts listed above are reused.
