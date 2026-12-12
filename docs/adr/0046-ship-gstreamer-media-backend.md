# 0046 — Ship a GStreamer media backend

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

Wine decodes video and audio in `winegstreamer`, whose Unix side wraps GStreamer. Wine was configured
`--without-gstreamer`, so the Unix side did not exist and the first call into it aborts the game with
`Call from ... to unimplemented function winegstreamer.dll.winegstreamer_create_wm_sync_reader`. Seen through Steam:
Grand Theft Auto: San Andreas hangs at its splash after the legal screen (its intro movies are MPEG-1 `.mpg` files)
and Call of Juarez: Gunslinger aborts through `wmvcore` (Windows Media Video and Audio). Every game that plays a movie
through DirectShow, Media Foundation or Windows Media hits the same wall.

Proton solves it by building GStreamer and FFmpeg's decoders with Wine and pointing GStreamer at them
(`GST_PLUGIN_SYSTEM_PATH_1_0`, and a registry directory in the compatibility data). Its `Makefile.in` builds
gstreamer, gst-plugins-base, -good and -bad with `-Dauto_features=disabled` and a short list of enabled plugins, and
gst-libav against an FFmpeg configured `--disable-everything`.

## Considered Options

- Keep Wine without GStreamer and stub movies per game (a quirk that removes the intro files, or a native replacement).
- Link a GStreamer from Homebrew.
- Build a minimal GStreamer and an LGPL FFmpeg from pinned sources, as Proton does, and ship them in the runtime.

## Decision Outcome

Chosen option: "Build a minimal GStreamer and an LGPL FFmpeg from pinned sources". Homebrew's libraries are arm64 and
unpinned, and a quirk fixes one game at a time while the cause is a missing component.

`scripts/build-gstreamer.sh` (one owner, beside `scripts/build-wine-libs.sh`, which keeps the libraries Wine
`dlopen`s) builds for x86_64 with the runtime's deployment target, from archives pinned in `sbom.cdx.json` (the versions are
there): GLib (with libffi, PCRE2 and the proxy-libintl stub that GLib itself falls back to; no gettext), GStreamer
(core, plugins-base, -good, -bad and -ugly) and FFmpeg with gst-libav. Everything is `-Dauto_features=disabled` with the
plugins listed in `STAGED_PLUGINS` enabled; the rest of what the builds install is dropped. The runtime gets the
libraries in `lib/` and the plugins in `lib/gstreamer-1.0/`, all with `@rpath` install names and `@loader_path`
rpaths, so they load from wherever the runtime is. Wine is configured `--with-gstreamer`, which makes a missing
GStreamer a configure error. `winegstreamer.so`, the one module that links the libraries, gets an rpath to `lib/` on its
own link line (`GSTREAMER_LIBS` of Wine's configure), not a global `LDFLAGS`: dyld lists every rpath it tried in
`dlerror()`, so an rpath on all Wine modules made failed `dlopen` messages longer for no reason
([0050](0050-truncate-wine-debug-messages.md)).
Leaf-name lookup through `DYLD_FALLBACK_LIBRARY_PATH`, as GnuTLS and FreeType are found, does not work for `@rpath`
install names, which GStreamer's own plugins and libraries need to find each other wherever the runtime is.

The plugins are what Wine's code and `decodebin` need to turn the formats games ship into raw audio and video:

| Source | Plugins | Why |
|---|---|---|
| GStreamer | `coreelements` | `capsfilter`, queues |
| plugins-base | `app`, `playback` (`decodebin`), `typefindfunctions`, `pbtypes`, `audioconvert`, `audioresample`, `videoconvertscale` | what `wg_parser.c` and `wg_transform.c` create |
| plugins-good | `audioparsers`, `deinterlace`, `videofilter`, `wavparse`, `id3demux`, `avi`, `isomp4` | MPEG audio, `videoflip` and `deinterlace` that Wine asks for, WAV, ID3 tags, AVI and MP4 |
| plugins-bad | `mpegpsdemux`, `videoparsersbad` | MPEG program streams; the MPEG-1/2, VC-1, H.264 and MPEG-4 parsers |
| plugins-ugly | `asf` | the ASF container of WMV and WMA, with no other element of that package |
| gst-libav | `libav` | the decoders below |

FFmpeg is built LGPL-2.1-or-later (no `--enable-gpl`, `--enable-version3` or `--enable-nonfree`), with
`--disable-everything --disable-autodetect --disable-programs` and only these decoders: MPEG-1 and MPEG-2 video,
MPEG-4 part 2 and MS-MPEG-4 v1 to v3 (DivX and Xvid AVI files), WMV1, WMV2, WMV3 and VC-1, H.264, MP1, MP2 and MP3
audio, WMA v1, v2 and Pro, and AAC, plus the parsers they use and the two filters libavfilter needs to exist. It has no
demuxers or encoders: containers are GStreamer's job.

The launcher sets the environment as Proton does, with the one difference that stock Wine does not read Proton's
`WINE_GST_REGISTRY_DIR`: `GST_PLUGIN_SYSTEM_PATH_1_0` is the runtime's `lib/gstreamer-1.0` alone, so no GStreamer
installed on the Mac is searched, and `GST_REGISTRY_1_0` is `registry.bin` in `gstreamer-1.0/` inside
`STEAM_COMPAT_DATA_PATH` (outside Steam, in `~/Library/Caches/gluon`), so the plugin scan costs the first start of a game
only and nothing is written to `~/.cache`. `scripts/smoke.sh` decodes an MPEG-1 and a WMV clip through Media Foundation
and the Windows Media sync reader (`tests/samples/media_test.c`), which fails on a runtime without the backend.

What is left out, compared with Proton: Orc (GStreamer's converters use their C code), dav1d, VPX, Ogg, Vorbis, Opus,
Theora, libsoup and HLS, Matroska and MPEG-TS demuxing, X11 and OpenGL elements, and Valve's media-converter, which
exists to transcode game videos for Linux. GPL plugins of gst-plugins-ugly (`a52dec`, `mpeg2dec`, `x264`, ...) stay
disabled by its `gpl` option, so nothing GPL or non-free is built. A game that needs another codec adds it to the
lists in the script.

### Consequences

- Good: games that play movies through `winegstreamer` can decode MPEG-1/2, Windows Media, MPEG-4 and H.264 video and
  MP2, MP3, WMA and AAC audio, from the container formats above. This is the check in `scripts/smoke.sh`; no game was
  re-tested through Steam for this decision.
- Good: one script, one stamp over the pins and flags, and the libraries are LGPL shared libraries the user can replace.
- Bad: the runtime grows by 17.6 MB in 42 files (3.7 MB of plugins, 5.5 MB of GStreamer libraries, 4.5 MB of FFmpeg and
  4.0 MB of GLib, GIO, libffi, PCRE2 and libintl) and 0.25 MB for `winegstreamer.so`, and the first build compiles
  eleven more archives. They are inputs of the runtime hash, so a bump rebuilds the prebuilt runtime
  ([0021](0021-content-addressed-prebuilt-runtime.md)).
- Bad: `libgio` and the RTP, RTSP and SDP libraries ship because `asfdemux` links them for streaming ASF.
- Bad: H.264, MPEG and AAC decoders are covered by codec patents in some countries, which the LGPL does not license;
  Proton ships the same decoders.
- Bad: eleven more pinned sources must be kept up to date, and a GStreamer bump has to keep working with the
  `winegstreamer` of the Wine base.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md), [BUILDING.md](../BUILDING.md), [LICENSES.md](../LICENSES.md),
[0020](0020-pin-dependencies-with-submodules-and-sbom.md), [0038](0038-ship-freetype-and-wine-fonts.md). Proton:
`Makefile.in` (`gst_orc`, `gstreamer`, `gst_base`, `gst_good`, `gst_bad`, `ffmpeg`, `gst_libav`) and the `proton` script
(`GST_PLUGIN_SYSTEM_PATH_1_0`, `WINE_GST_REGISTRY_DIR`) at the commit pinned as `proton-lsteamclient`.
