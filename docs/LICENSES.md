# Licenses

## Gluon itself
**GPL-3.0-or-later** (see `LICENSE`). Reason: the enabler is derived from NotProton, whose core is GPLv3.
GPLv3 is compatible with the other components below (LGPL-2.1-or-later, MIT, zlib, BSD-3-Clause).
Components are shipped as separate binaries, so their own licenses continue to apply to them.

## Components
| Component | License | Redistribute in `dist/gluon/`? |
|---|---|---|
| Wine (CodeWeavers LGPL Wine source 26.3.0, incl. winemac.drv, msync) | LGPL-2.1-or-later | Yes. Source offer: we build from CodeWeavers' public tarball `https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz` (sha256 pinned in `sbom.cdx.json`); our only changes are in `patches/wine-cx/`, published in this repo. Only the LGPL source is used; no CrossOver product binaries (which are proprietary) are used or redistributed |
| Proton launcher script, patches | BSD-3-Clause (Valve) | Yes, with notice (adapted as the `gluon` launcher) |
| lsteamclient (from Proton, via NotProton) | Steamworks SDK License (Valve) | **No** — fetched and built locally from Valve's source by the user (NotProton's `fetch.sh`); not committed |
| gluon_bridge.exe (own code, steam_helper idea) | GPL-3.0-or-later (Gluon) | Yes |
| Enabler (NotProton `dylib`) | GPL-3.0 (NotProton), uses Dobby (Apache-2.0) and cJSON (MIT) | Yes, GPL-3.0 |
| Overlay shim (NotProton `overlay-shim/overlay_shim.m`) | GPL-3.0 (NotProton `NOTICE`: bulk of the project is GPLv3; the file has no separate header or Valve-derived code) | Yes, built from source into `lib/libgluon_overlay_shim.dylib` |
| Overlay GL fix (`components/overlay-glfix/overlay_glfix.c`) | GPL-3.0-or-later (Gluon's own code) | Yes, built from source into `lib/libgluon_overlay_glfix.dylib` |
| DXMT | LGPL-2.1-or-later (CodeWeavers) | Yes |
| DXVK | zlib | Yes |
| vkd3d-proton | LGPL-2.1-or-later | Yes |
| KosmicKrisp / Mesa | MIT | Yes |
| FEX-Emu (optional) | MIT | Not bundled; user-provided |
| Rosetta 2 | Apple, proprietary | Not bundled; installed by macOS |
| MoltenVK-free Vulkan loader (Khronos) | Apache-2.0 | Yes |
| nettle 3.10.1 (GnuTLS dependency) | LGPL-3.0-or-later / GPL-2.0-or-later (dual) | Yes, as dylibs (`libnettle`, `libhogweed`) in `dist/gluon/lib` |
| GnuTLS 3.8.9 (Wine schannel TLS) | LGPL-2.1-or-later | Yes, as dylib (`libgnutls`) in `dist/gluon/lib` |
| CPython 3.13 via python-build-standalone (astral-sh, release 20261124, aarch64 `install_only_stripped`, pinned with sha256 in `sbom.cdx.json`) | PSF License 2.0 (CPython); python-build-standalone build scripts MPL-2.0; statically linked/bundled libraries keep their own permissive licenses (OpenSSL Apache-2.0, libffi MIT, SQLite public domain, expat MIT, zlib, bzip2, xz/liblzma public domain/0BSD, mpdecimal BSD-2-Clause, libedit/ncurses from the system) | Yes, embedded unmodified in `runtime/python/` (stdlib subset only: no tkinter, IDLE, pip, tests); `share/licenses/python-LICENSE.txt` ships the PSF text. Full per-library license texts are in the upstream release's full (non-`install_only`) archive: https://github.com/astral-sh/python-build-standalone/releases/tag/20261124 |
| FreeType | FTL / GPLv2 | Yes |
| Game Porting Toolkit / D3DMetal | Apple, proprietary | **Never.** User imports with `scripts/import-gptk.sh` using their own Apple ID download |
| Steam client | Valve, proprietary | Never |

## Rules
- No proprietary binary may be committed (guarded by `.gitignore`; verify with `git ls-files | grep -Ei 'd3dmetal|crossover'`).
- NotProton's repository mixes licenses; see its `NOTICE`. Only the parts listed above are reused.
