#!/usr/bin/env bash
# Builds the x86_64 GStreamer media backend Wine's winegstreamer loads, from pinned sources, into
# build/gstreamer-x86_64, and stages it in <dist>/lib (libraries) and <dist>/lib/gstreamer-1.0 (plugins):
#   - GLib (with libffi, PCRE2 and a stub libintl): what GStreamer is written against.
#   - GStreamer core, plugins-base (decodebin, converters), plugins-good (audio parsers, deinterlace, AVI and MP4),
#     plugins-bad (MPEG program stream demuxer, video parsers) and plugins-ugly (ASF demuxer only).
#   - FFmpeg (LGPL only, no GPL or nonfree code, built with just the decoders games need) and gst-libav, which exposes
#     those decoders to GStreamer.
# Nothing GPL or encumbered by a non-free license is built: gst-plugins-ugly's GPL plugins stay disabled. No host
# packages are installed. build.sh puts the prefix on PKG_CONFIG_PATH so Wine's configure finds gstreamer-1.0, and
# Wine's winegstreamer links against it.
#
# Every library is installed with an @rpath install name and an rpath to its own directory and to its parent (plugins
# live one directory below the libraries), so the staged files load from wherever the runtime is.
#
# Usage: scripts/build-gstreamer.sh        (environment: DIST selects the runtime tree, default dist/gluon)
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly PFX="$GSTREAMER_PREFIX"
readonly DL="$ROOT/build/dl"
readonly LOGS="$LOGS_DIR"
readonly OUT="${DIST:-$ROOT/dist/gluon}"
readonly DEPS="$ROOT/scripts/deps.sh" # URLs and sha256 pins live in sbom.cdx.json
# Build order: each one needs the ones before it. FFmpeg comes before gst-libav, which links against it.
readonly LIBS=(libffi pcre2 glib gstreamer gst-plugins-base gst-plugins-good gst-plugins-bad gst-plugins-ugly ffmpeg
  gst-libav)
# Libraries Wine's winegstreamer links against (gstreamer-1.0, -video, -audio and -tag pkg-config modules); their
# dependencies are found from the files themselves.
readonly WINE_LINKED_LIBS=(libgstreamer-1.0.0.dylib libgstvideo-1.0.0.dylib libgstaudio-1.0.0.dylib
  libgsttag-1.0.0.dylib)
# The plugins that ship, one per file in lib/gstreamer-1.0. Anything else the builds install is dropped, so the runtime
# holds exactly the elements Wine's media code (and decodebin's autoplugging) can use:
#   coreelements: capsfilter, queue and the other basic elements.   app: appsrc, appsink.
#   playback: decodebin.   typefindfunctions: stream type detection.   pbtypes, audioconvert, audioresample,
#   videoconvertscale: format conversion.   audioparsers: MPEG audio, AAC, AC-3 parsers.   deinterlace, videofilter
#   (videoflip), wavparse, id3demux: what winegstreamer asks for or media files carry.   avi, isomp4: containers.
#   mpegpsdemux, videoparsersbad: MPEG program streams and the parsers MPEG, VC-1, H.264 and MPEG-4 video need.
#   asf: the ASF container of WMV and WMA.   libav: the FFmpeg decoders below.
readonly STAGED_PLUGINS=(coreelements app playback typefindfunctions pbtypes audioconvert audioresample
  videoconvertscale audioparsers deinterlace videofilter wavparse id3demux avi isomp4 mpegpsdemux videoparsersbad asf
  libav)
JOBS="$(cpu_count)"
readonly JOBS

# Sources are unpacked here and removed after the build.
readonly SRC_DIR="$ROOT/build/gstreamer-src"
readonly CROSS_FILE="$ROOT/build/gstreamer-cross.ini"

# FFmpeg decoders, the ones Windows games' movies need: MPEG-1/2 video and MPEG-1/2 audio (program streams), Windows
# Media Video 1/2/3 and VC-1 and Windows Media Audio 1/2/Pro (ASF), the MPEG-4 family of DivX/Xvid AVI files, H.264
# and AAC (MP4).
readonly FFMPEG_DECODERS=(mpeg1video mpeg2video mpeg4 msmpeg4v1 msmpeg4v2 msmpeg4v3 wmv1 wmv2 wmv3 vc1 h264
  mp1float mp2float mp3float wmav1 wmav2 wmapro aac)
# The parsers FFmpeg's decoders and gst-libav use to find frame boundaries; libavfilter needs a source and a sink.
readonly FFMPEG_PARSERS=(mpegvideo mpegaudio mpeg4video h264 vc1 aac)
readonly FFMPEG_FILTERS=(buffer buffersink abuffer abuffersink null anull)

# macho_deps <file>: the install names a Mach-O file links against that are not part of macOS (its own install name
# is not one of them).
macho_deps() {
  local id
  id="$(otool -D "$1" | sed -n 2p)"
  otool -L "$1" | sed -n 's/^[[:space:]]\([^ ]*\) (.*/\1/p' | grep -v -E '^(/usr/lib/|/System/)' \
    | grep -v -x -F -e "${id:-/}" || true
}

# make_rpath_relative: libtool and some meson projects install libraries under their absolute install name, meson
# keeps the build directory as an rpath, and gstreamer-1.0.pc asks every program that links it to add the prefix as an
# rpath. All of that would end up in what is linked against them. Turns every install name and dependency inside the
# prefix into @rpath/<name>, as the other libraries already have, and drops the rpaths that point into the prefix,
# before the next library is built.
make_rpath_relative() {
  local f dep id rpath pc
  for f in "$PFX"/lib/*.dylib "$PFX"/lib/gstreamer-1.0/*.dylib; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    id="$(otool -D "$f" | sed -n 2p)"
    case "$id" in "$PFX"/*) install_name_tool -id "@rpath/$(basename "$id")" "$f" ;; esac
    for dep in $(macho_deps "$f"); do
      case "$dep" in "$PFX"/*) install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$f" ;; esac
    done
    for rpath in $(otool -l "$f" | awk '$1 == "path" { print $2 }'); do
      case "$rpath" in "$PFX"/*) install_name_tool -delete_rpath "$rpath" "$f" ;; esac
    done
  done
  for pc in "$PFX"/lib/pkgconfig/*.pc; do
    sed 's| -Wl,-rpath,[^ ]*||' "$pc" >"$pc.tmp" && mv "$pc.tmp" "$pc"
  done
}

# meson_build <option>...: configures, builds and installs the meson project in the current directory. (The build
# functions run where errexit is off, so each step is chained.)
meson_build() {
  meson setup build --cross-file "$CROSS_FILE" --prefix="$PFX" --libdir=lib --buildtype=release \
    -Dauto_features=disabled "$@" \
    && ninja -C build -j"$JOBS" && meson install -C build
}

build_libffi() (
  ./configure --host=x86_64-apple-darwin --prefix="$PFX" --disable-static --disable-docs --disable-multi-os-directory \
    && make -j"$JOBS" && make install
)

# GLib only uses the 8-bit PCRE2 library, so the 16 and 32-bit ones are not built.
build_pcre2() (
  ./configure --host=x86_64-apple-darwin --prefix="$PFX" --disable-static --disable-pcre2-16 --disable-pcre2-32 \
    && make -j"$JOBS" && make install
)

# GLib needs a libintl on macOS. The proxy-libintl stub (LGPL-2.0-or-later) is what GLib itself falls back to; it does
# no translation, which Gluon does not need. It is unpacked where GLib's own fallback expects it.
build_glib() (
  tar -C subprojects -xf "$("$DEPS" fetch proxy-libintl "$DL/$("$DEPS" get proxy-libintl file)")" \
    && meson_build -Dtests=false -Dinstalled_tests=false -Dnls=disabled -Dman-pages=disabled -Dintrospection=disabled \
    -Dlibmount=disabled -Dselinux=disabled -Dxattr=false -Dlibelf=disabled -Dsysprof=disabled -Ddtrace=disabled \
    -Dsystemtap=disabled -Dglib_debug=disabled -Ddocumentation=false
)

build_gstreamer() (
  meson_build -Dgst_parse=false -Dtools=disabled -Dbenchmarks=disabled \
    -Dbash-completion=disabled -Dexamples=disabled -Dtests=disabled -Dintrospection=disabled -Dnls=disabled \
    -Ddoc=disabled
)

build_gst_plugins_base() (
  meson_build -Dapp=enabled -Daudioconvert=enabled -Daudioresample=enabled -Dplayback=enabled -Dpbtypes=enabled \
    -Dtypefind=enabled -Dvideoconvertscale=enabled -Dorc=disabled -Dtools=disabled -Dexamples=disabled \
    -Dtests=disabled -Dintrospection=disabled -Dnls=disabled -Ddoc=disabled
)

build_gst_plugins_good() (
  meson_build -Daudioparsers=enabled -Ddeinterlace=enabled -Dvideofilter=enabled -Dwavparse=enabled \
    -Did3demux=enabled -Davi=enabled -Disomp4=enabled -Dorc=disabled -Dexamples=disabled -Dtests=disabled \
    -Dnls=disabled -Ddoc=disabled
)

build_gst_plugins_bad() (
  meson_build -Dmpegdemux=enabled -Dvideoparsers=enabled -Dtools=disabled -Dexamples=disabled -Dtests=disabled \
    -Dintrospection=disabled -Dnls=disabled -Ddoc=disabled
)

# The GPL plugins of gst-plugins-ugly (a52dec, mpeg2dec, x264, ...) are off by the `gpl` option and stay off.
build_gst_plugins_ugly() (
  meson_build -Dasfdemux=enabled -Dgpl=disabled -Dtests=disabled -Dnls=disabled -Ddoc=disabled
)

# An LGPL-2.1-or-later FFmpeg: no --enable-gpl, --enable-version3 or --enable-nonfree, and --disable-autodetect keeps
# it from linking system libraries (Homebrew's included) it happens to find.
build_ffmpeg() (
  local min args=() item
  min="$(min_macos)"
  for item in "${FFMPEG_DECODERS[@]}"; do args+=("--enable-decoder=$item"); done
  for item in "${FFMPEG_PARSERS[@]}"; do args+=("--enable-parser=$item"); done
  for item in "${FFMPEG_FILTERS[@]}"; do args+=("--enable-filter=$item"); done
  ./configure --prefix="$PFX" --enable-cross-compile --arch=x86_64 --target-os=darwin --cc="clang -arch x86_64" \
    --x86asmexe=nasm --install-name-dir=@rpath --disable-everything --disable-autodetect --disable-programs \
    --disable-doc --disable-debug --disable-static --enable-shared --disable-network --disable-swscale \
    --extra-cflags="-mmacosx-version-min=$min" \
    --extra-ldflags="-mmacosx-version-min=$min -Wl,-rpath,@loader_path -Wl,-rpath,@loader_path/.." \
    "${args[@]}" \
    && make -j"$JOBS" && make install
)

build_gst_libav() (
  meson_build -Dtests=disabled -Ddoc=disabled
)

# write_cross_file: the meson description of the x86_64 target. GStreamer's build tools (glib-mkenums, ...) and
# configure-time tests run under Rosetta, so no exe wrapper is needed. pkg-config sees only the prefix.
write_cross_file() {
  local min="$1"
  cat >"$CROSS_FILE" <<EOF
[binaries]
c = ['clang', '-arch', 'x86_64']
cpp = ['clang++', '-arch', 'x86_64']
objc = ['clang', '-arch', 'x86_64']
objcpp = ['clang++', '-arch', 'x86_64']
ar = 'ar'
strip = 'strip'
pkg-config = 'pkg-config'

[host_machine]
system = 'darwin'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
subsystem = 'macos'

[properties]
needs_exe_wrapper = false

[built-in options]
c_args = ['-mmacosx-version-min=$min']
objc_args = ['-mmacosx-version-min=$min']
objc_link_args = ['-mmacosx-version-min=$min']
objcpp_args = ['-mmacosx-version-min=$min']
objcpp_link_args = ['-mmacosx-version-min=$min']
c_link_args = ['-mmacosx-version-min=$min', '-Wl,-rpath,@loader_path', '-Wl,-rpath,@loader_path/..']
pkg_config_path = ['$PFX/lib/pkgconfig']
EOF
}

# build_library <name>: unpacks the pinned archive and runs the library's build_<name> in its source directory.
build_library() {
  local name="$1" version archive dir
  version="$("$DEPS" get "$name" version)"
  archive="$("$DEPS" fetch "$name" "$DL/$("$DEPS" get "$name" file)")"
  tar -C "$SRC_DIR" -xf "$archive"
  dir="$SRC_DIR/$name-$version"
  log "$name (log: build/logs/$name.log)"
  (cd "$dir" && "build_${name//-/_}" && make_rpath_relative) >"$LOGS/$name.log" 2>&1 \
    || die "$name failed, see build/logs/$name.log"
}

build_all() {
  local name min
  rm -rf "$SRC_DIR"
  mkdir -p "$SRC_DIR"
  min="$(min_macos)"
  write_cross_file "$min"
  export CC="clang -arch x86_64" CXX="clang++ -arch x86_64" MACOSX_DEPLOYMENT_TARGET="$min"
  export CFLAGS="-O2 -mmacosx-version-min=$min" LDFLAGS="-mmacosx-version-min=$min -Wl,-rpath,@loader_path"
  # Only the prefix: Homebrew's arm64 libraries must not be found.
  export PKG_CONFIG_LIBDIR="$PFX/lib/pkgconfig:$PFX/share/pkgconfig"
  unset PKG_CONFIG_PATH
  export PATH="$PFX/bin:$PATH"
  for name in "${LIBS[@]}"; do
    build_library "$name"
  done
  rm -rf "$SRC_DIR"
}

# staged_libraries: the libraries that ship, one name per line: those Wine links plus everything the plugins and they
# need, found by following install names (@rpath/<name>) through the prefix.
staged_libraries() {
  local pending=("${WINE_LINKED_LIBS[@]}") seen="" name dep f
  for name in "${STAGED_PLUGINS[@]}"; do
    f="$PFX/lib/gstreamer-1.0/libgst$name.dylib"
    [[ -f "$f" ]] || die "plugin $name was not built ($f)"
    for dep in $(macho_deps "$f"); do pending+=("${dep#@rpath/}"); done
  done
  while [[ ${#pending[@]} -gt 0 ]]; do
    name="${pending[0]}"
    pending=("${pending[@]:1}")
    grep -q -x -F -- "$name" <<<"$seen" && continue
    seen+="$name"$'\n'
    [[ -f "$PFX/lib/$name" ]] || die "$name is needed but not in $PFX/lib"
    for dep in $(macho_deps "$PFX/lib/$name"); do pending+=("${dep#@rpath/}"); done
  done
  printf '%s' "$seen" | sort
}

# Copies the libraries and the plugins, strips local symbols and signs the copies (strip invalidates signatures).
stage() {
  local name f
  rm -rf "$OUT/lib/gstreamer-1.0"
  mkdir -p "$OUT/lib/gstreamer-1.0"
  for name in $(staged_libraries); do
    cp -f "$PFX/lib/$name" "$OUT/lib/$name"
  done
  for name in "${STAGED_PLUGINS[@]}"; do
    cp -f "$PFX/lib/gstreamer-1.0/libgst$name.dylib" "$OUT/lib/gstreamer-1.0/"
  done
  for f in $(staged_libraries | sed "s|^|$OUT/lib/|") "$OUT"/lib/gstreamer-1.0/*.dylib; do
    strip -x "$f"
    codesign -f -s - "$f" >/dev/null 2>&1
  done
}

# Fails when a staged file asks for a library that is not staged next to it (or one level up, for plugins) or searches
# a directory outside the runtime, which would only work on the machine that built it.
check_staged() {
  local f dep dir rpath
  for f in "$OUT"/lib/gstreamer-1.0/*.dylib $(staged_libraries | sed "s|^|$OUT/lib/|"); do
    dir="$(dirname "$f")"
    for rpath in $(otool -l "$f" | awk '$1 == "path" { print $2 }'); do
      case "$rpath" in @loader_path | @loader_path/..) ;; *) die "$f searches $rpath, outside the runtime" ;; esac
    done
    for dep in $(macho_deps "$f"); do
      case "$dep" in
        @rpath/*)
          [[ -f "$dir/${dep#@rpath/}" || -f "$dir/../${dep#@rpath/}" ]] || die "$f needs ${dep#@rpath/}, not staged"
          ;;
        *) die "$f links $dep, which is not relocatable" ;;
      esac
    done
  done
}

# The pinned archives, the build flags (this script) and the deployment target decide what the prefix holds.
inputs_stamp() {
  printf '%s+%s+macos%s\n' "$("$DEPS" hash "${LIBS[@]}" proxy-libintl)" "$(sha256_file "${BASH_SOURCE[0]}")" \
    "$(min_macos)"
}

main() {
  mkdir -p "$DL" "$LOGS" "$OUT/lib"
  local stamp
  stamp="$(inputs_stamp)"
  if [[ "$(cat "$PFX/.gluon-stamp" 2>/dev/null || true)" == "$stamp" ]]; then
    echo "GStreamer already built"
  else
    rm -rf "$PFX" && mkdir -p "$PFX"
    build_all
    printf '%s\n' "$stamp" >"$PFX/.gluon-stamp"
  fi
  stage
  check_staged
  echo "GStreamer staged in $OUT/lib and $OUT/lib/gstreamer-1.0"
}

main "$@"
