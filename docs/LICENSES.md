# Licenses

## Gluon itself
**GPL-3.0-or-later** (see `LICENSE`; reasoning in [ADR 0011](adr/0011-license-gpl-3-or-later.md), amended by
[ADR 0033](adr/0033-lsteamclient-redistribution-and-licensing.md)). Components are shipped as separate binaries, so
their own licenses continue to apply to them. The authoritative inventory with versions is `sbom.cdx.json`.

## Components
Gluon.app holds the Steam tool (the launcher, the enabler and its anchors); the runtimes it downloads hold everything
else in the table. "The runtime" below means each runtime of a variant (`cx`, `arm64`) that holds the component.

| Component | License | Redistributed? |
|---|---|---|
| Wine (CodeWeavers LGPL Wine source 26.3.0, incl. winemac.drv, msync; [ADR 0009](adr/0009-codeweavers-lgpl-wine-as-wine-base.md)) | LGPL-2.1-or-later | Yes. Source offer: we build from CodeWeavers' public tarball `https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz` (sha256 pinned in `sbom.cdx.json`); our only changes are in `patches/wine-cx/`, published in this repo. Only the LGPL source is used; no CrossOver product binaries (which are proprietary) are used or redistributed. In the `cx` runtime |
| Wine (WineHQ release, built as ARM64EC) | LGPL-2.1-or-later | Yes, in the `arm64` runtime. Built from the WineHQ release tarball pinned in `sbom.cdx.json` (`wine-arm64`) with Gluon's changes in `patches/wine-arm64/` |
| Proton launcher script, patches | BSD-3-Clause (Valve) | Yes, with notice (design reused by the Swift `gluon` launcher) |
| lsteamclient (from Proton `164e0cc`, with `patches/lsteamclient/` + `components/lsteamclient/`) | Steamworks SDK License (Valve) + LGPL-2.1-or-later (Wine-derived files such as `cxx.h`) | **Yes** — compiled from pinned source into `lsteamclient.dll` (i386 and the variant's 64-bit Windows code) and `lsteamclient.so` (the variant's Unix side) and shipped in the runtimes; not committed in git ([ADR 0033](adr/0033-lsteamclient-redistribution-and-licensing.md)) |
| gluon_bridge.exe (own code, steam_helper idea) | GPL-3.0-or-later (Gluon) | Yes |
| Enabler (`components/enabler`) | GPL-3.0-or-later (Gluon), uses Dobby (Apache-2.0) | Yes, built from source into the tool's `lib/libgluon_enabler.dylib` |
| Overlay shim (`components/overlay-shim`) | GPL-3.0-or-later (Gluon) | Yes, built from source into `lib/libgluon_overlay_shim.dylib` |
| Overlay GL fix (`components/overlay-glfix/overlay_glfix.c`) | GPL-3.0-or-later (Gluon's own code) | Yes, built from source into `lib/libgluon_overlay_glfix.dylib` |
| DXMT (v0.81 source, `third_party/dxmt`, built with `patches/dxmt/`; [ADR 0060](adr/0060-build-dxmt-from-source.md)) | LGPL-2.1-or-later (CodeWeavers); some files derive from DXVK (zlib); `libs/DXBCParser` is Microsoft's DXBC parser (MIT; the notice is in the header of each file, `third_party/dxmt/libs/DXBCParser/*`, and its text is under "DXBCParser notice" below, which ships with the runtime) | Yes, built from source into `lib/dxmt` (PE DLLs and `winemetal.so`) and `lib/wine/<arch>-unix/winemetal.so`, separate libraries that can be relinked or replaced. The modified source is the submodule commit (`sbom.cdx.json`: `dxmt`) with `patches/dxmt/` applied in order |
| LLVM 15.0.7 (static libraries linked into DXMT's `winemetal.so`; only the libraries are built, from the pinned `llvm-project` archive) | Apache-2.0 WITH LLVM-exception, compatible with DXMT's LGPL-2.1-or-later in the same library | Yes, as part of `winemetal.so` |
| DXVK | zlib | Yes |
| vkd3d-proton | LGPL-2.1-or-later | Yes |
| KosmicKrisp / Mesa | MIT | Not currently staged (experimental, optional; MIT if staged) |
| FEX-Emu (`fex`) with the FEX-darwin patch queue (`fex-darwin`) | MIT | Yes, in the `arm64` runtime's `lib/wine/aarch64-{windows,unix}/`: built from the upstream FEX commit and the FEX-darwin commit pinned in `sbom.cdx.json`, plus `patches/fex/` |
| {fmt} (`fex-fmt`, FEX submodule) | MIT | Yes, linked statically into FEX |
| range-v3 (`fex-range-v3`, FEX submodule) | BSL-1.0 | Yes, compiled into FEX (header-only) |
| rpmalloc, FEX's fork (`fex-rpmalloc`, FEX submodule) | Unlicense or 0BSD, as its `UNLICENSE` and `LICENSE` files state | Yes, linked statically into FEX |
| unordered_dense (`fex-unordered-dense`, FEX submodule) | MIT | Yes, compiled into FEX (header-only) |
| xxHash library (`fex-xxhash`, FEX submodule) | BSD-2-Clause | Yes, linked statically into FEX |
| cpp-optparse (`fex-cpp-optparse`, FEX submodule) | MIT | Yes, linked statically into FEX |
| llvm-mingw (`arm64` build toolchain) | ISC (its scripts), Apache-2.0 WITH LLVM-exception (LLVM) | The compiler and the other tools are not redistributed (build-time cross-compiler pinned in `sbom.cdx.json`); the libraries it links into PE files are, in the next two rows |
| LLVM runtime libraries from llvm-mingw: compiler-rt builtins, libc++, libc++abi, libunwind | Apache-2.0 WITH LLVM-exception; some compiler-rt files are under the legacy MIT and UIUC licenses, which llvm-mingw's `LICENSE.TXT` reproduces | Yes, statically linked into the `arm64` runtime's PE files built with llvm-mingw: FEX's `libarm64ecfex.dll` and `libwow64fex.dll` (libc++, libc++abi, libunwind and the builtins; FEX's MinGW toolchain file links with `-static`) and, where the linker needs them, the builtins in the others. The LLVM exception lifts the notice conditions of Apache-2.0 for object code; the runtime carries llvm-mingw's `LICENSE.TXT` as `share/licenses/llvm-mingw-LICENSE.TXT` for the legacy files. Source: llvm-project, at the version of the pinned llvm-mingw release |
| mingw-w64 runtime (startup objects, `libmingw32`, `libmingwex`, the import libraries): llvm-mingw's copy for `arm64`, GNU mingw-w64 14.0.0 (Homebrew, pinned in `scripts/check-build-tools.sh`) for `cx` | ZPL-2.1; files marked as public domain, BSD or LGPL keep those licenses | Yes, statically linked into the PE files the toolchain builds (FEX's DLLs, `gluon_bridge.exe`, `lsteamclient.dll`). ZPL-2.1 asks binary distributions to reproduce its notice: [mingw-w64 notice](#mingw-w64-notice). Source: `https://www.mingw-w64.org` |
| libgcc of the GCC in Homebrew's `mingw-w64` (`cx`) | GPL-3.0-or-later WITH GCC-exception-3.1 (GCC Runtime Library Exception) | Yes, statically linked into the `cx` runtime's PE files that GCC links (`gluon_bridge.exe`, `lsteamclient.dll`). The exception allows it next to code under other licenses; Gluon itself is GPL-3.0-or-later. Source: the GCC release of that formula, `https://gcc.gnu.org` |
| Rosetta 2 | Apple, proprietary | Not bundled; installed by macOS |
| nettle 3.10.1 (GnuTLS dependency) | LGPL-3.0-or-later / GPL-2.0-or-later (dual) | Yes, as dylibs (`libnettle`, `libhogweed`) in the runtime's `lib` |
| GnuTLS 3.8.9 (Wine schannel TLS) | LGPL-2.1-or-later | Yes, as dylib (`libgnutls`) in the runtime's `lib` |
| FreeType 2.13.3 (Wine font engine) | FTL or GPL-2.0-only (dual; Gluon uses it under the FTL, see below) | Yes, as dylib (`libfreetype`) in the runtime's `lib`, built without its optional codecs; Wine's own fonts (`fonts/*.ttf` from the Wine source, LGPL-2.1-or-later) go to the runtime's `share/wine/fonts` |
| GLib 2.90.2 (GStreamer's base library) | LGPL-2.1-or-later | Yes, as dylibs (`libglib`, `libgobject`, `libgmodule`, `libgio`) in the runtime's `lib`; source `https://download.gnome.org/sources/glib/2.90/glib-2.90.2.tar.xz` |
| libffi 3.5.2 (GLib dependency) | MIT | Yes, as dylib (`libffi`) in the runtime's `lib`; source `https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz` |
| PCRE2 10.49 (GLib dependency) | BSD-3-Clause with the PCRE2 exception for binary distribution | Yes, as dylib (`libpcre2-8`, 8-bit only) in the runtime's `lib`; source `https://github.com/PCRE2Project/pcre2/releases/download/pcre2-10.49/pcre2-10.49.tar.gz` |
| proxy-libintl 0.5 (GLib's `libintl`, a stub without translations) | LGPL-2.0-or-later | Yes, as dylib (`libintl`) in the runtime's `lib`; source `https://github.com/frida/proxy-libintl/archive/refs/tags/0.5.tar.gz` |
| GStreamer 1.28.10: core, plugins-base, plugins-good, plugins-bad, plugins-ugly (media backend of Wine's winegstreamer; [ADR 0046](adr/0046-ship-gstreamer-media-backend.md)) | LGPL-2.1-or-later | Yes, as dylibs in the runtime's `lib` and plugins in the runtime's `lib/gstreamer-1.0`, built with only the plugins listed in `scripts/build-gstreamer.sh`. From plugins-ugly only `asfdemux` is built; its GPL plugins (`gpl` option) are disabled. Source `https://gstreamer.freedesktop.org/src/<package>/<package>-1.28.10.tar.xz` |
| FFmpeg 8.1.4 with gst-libav 1.28.10 (decoders for GStreamer) | LGPL-2.1-or-later (FFmpeg built without `--enable-gpl`, `--enable-version3` and `--enable-nonfree`; gst-libav is LGPL-2.1-or-later) | Yes, as dylibs (`libavcodec`, `libavformat`, `libavfilter`, `libavutil`) in the runtime's `lib` and `libgstlibav` in the runtime's `lib/gstreamer-1.0`, with only the decoders and parsers listed in `scripts/build-gstreamer.sh`; source `https://ffmpeg.org/releases/ffmpeg-8.1.4.tar.xz` and `https://gstreamer.freedesktop.org/src/gst-libav/gst-libav-1.28.10.tar.xz` |
| Wine Mono 10.4.1 / 11.3.0 (.NET Framework replacement) | Per component, as its `COPYING` states: Mono is LGPL or MIT X11 (ICSharpCode.SharpZipLib is GPL with an exception, `mcs/jay` is BSD), the VB.NET class libraries are MIT X11 and the compiler LGPL v2, FNA is Ms-PL and MIT with zlib-licensed native libraries (FAudio, FNA3D, MojoShader, SDL3), winforms, wpf, monoDX and System.Speech are MIT; the binary archive carries no license texts | Yes, unmodified from the pinned release archive (`sbom.cdx.json`: `wine-mono` 10.4.1 in the `cx` runtime's `share/wine/mono/wine-mono-10.4.1/`, `wine-mono-arm64` 11.3.0 in the `arm64` runtime's; [ADR 0037](adr/0037-ship-wine-mono.md)). Source and `COPYING`: `https://gitlab.winehq.org/mono/wine-mono` |
| Wine Gecko 2.47.4 (browser engine behind `mshtml`, x86 and x86_64) | Mozilla Public License 2.0, as the license headers of its Mozilla files state; `mozavcodec.dll` and `mozavutil.dll` are FFmpeg libraries that state LGPL version 2.1 or later. The binary archives carry no license texts | Yes, unmodified from the pinned release archives (`sbom.cdx.json`), in every runtime's `share/wine/gecko/wine-gecko-2.47.4-x86/` and `-x86_64/` ([ADR 0043](adr/0043-ship-wine-gecko.md)). Source: `https://gitlab.winehq.org/wine/wine-gecko` |
| Game Porting Toolkit / D3DMetal | Apple, proprietary | **Never.** User imports it from their own Apple ID download ([ADR 0032](adr/0032-gptk-import-only-no-redistribution.md)) |
| Steam client | Valve, proprietary | Never |
| Valve's `legacycompat` files (`Steam.dll`, `steamclient.dll`, `steamclient64.dll` and `SteamService.exe` from the `bins_misc_ubuntu12` client package) | Valve, proprietary | **Never.** The user's Mac downloads them from Valve's client CDN, checked against Valve's manifest, into `~/Library/Application Support/gluon/legacycompat` ([ADR 0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md), [ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)) |

## FreeType notice
FreeType is offered under the FreeType License (`docs/FTL.TXT` in its tarball) or the GPL-2.0-only; Gluon chooses the
FTL, because the FTL is compatible with GPL-3.0-or-later and the GPLv2 is not. The FTL has two conditions that apply to
Gluon: source redistribution must keep `FTL.TXT` and the copyright notices (Gluon redistributes no FreeType source: the
build downloads the pinned tarball, and `SOURCE.txt` in the app's `Licenses` folder gives its URL and checksum), and
binary redistribution must say in the distribution documentation that the software is based in part on the work of the
FreeType Team. This file is that documentation (it ships as `Licenses/LICENSES.md` in the DMG and in the app's `legal`
folder):

> Portions of this software are copyright © 2024 The FreeType Project (www.freetype.org). All rights reserved.

## mingw-w64 notice
The PE files of the runtimes contain parts of the mingw-w64 runtime, which is under the Zope Public License 2.1
(files it marks as public domain, BSD or LGPL excepted). As that license requires of binary distributions:

> Copyright (c) 2009 - 2013 by the mingw-w64 project. See the AUTHORS file of mingw-w64 for the list of contributors.
>
> Redistribution and use in source and binary forms, with or without modification, are permitted provided that the
> following conditions are met:
>
> 1. Redistributions in source code must retain the accompanying copyright notice, this list of conditions, and the
>    following disclaimer.
> 2. Redistributions in binary form must reproduce the accompanying copyright notice, this list of conditions, and the
>    following disclaimer in the documentation and/or other materials provided with the distribution.
> 3. Names of the copyright holders must not be used to endorse or promote products derived from this software without
>    prior written permission from the copyright holders.
> 4. The right to distribute this software or to use it for any purpose does not give you the right to use Servicemarks
>    (sm) or Trademarks (tm) of the copyright holders. Use of them is covered by separate agreement with the copyright
>    holders.
> 5. If any files are modified, you must cause the modified files to carry prominent notices stating that you changed
>    the files and the date of any change.
>
> THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS "AS IS" AND ANY EXPRESSED OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
> LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO
> EVENT SHALL THE COPYRIGHT HOLDERS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
> CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA,
> OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
> LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF
> ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

## Rules
- No proprietary binary or tracked binary artifact may be committed (guarded by `.gitignore` and `scripts/lint.sh`,
  which rejects tracked `d3dmetal` or `crossover` paths and built binaries).

## DXBCParser notice
DXMT's `libs/DXBCParser` is compiled into its DLLs. The tree has no license file for it, only the line "Copyright (c)
Microsoft Corporation. Licensed under the MIT License." in each source file, so the text of the license is given here,
and `scripts/stage-runtime.sh` ships this file as `share/licenses/LICENSES.md`.

```
MIT License

Copyright (c) Microsoft Corporation.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
