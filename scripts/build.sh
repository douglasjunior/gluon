#!/bin/bash
# Builds Wine from CodeWeavers' public LGPL source (x86_64, run under Rosetta 2), stages the graphics backends, the
# Steam integration and the test samples into dist/gluon/.
#
# Usage: ./scripts/build.sh [--wine=cx|upstream] [--clean] [--help]
#
# This script never installs host packages. If a tool is missing it prints what is needed and exits.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly BUILD="$ROOT/build"
readonly LOGS="$LOGS_DIR"
readonly DEPS="$ROOT/scripts/deps.sh"
JOBS="$(cpu_count)"
readonly JOBS

# FreeType and GStreamer are required, so a configure that does not find them fails instead of building a Wine without
# fonts or without a media backend.
readonly WINE_CONFIGURE_ARGS=(
  "--enable-archs=i386,x86_64" --with-mingw --host=x86_64-apple-darwin --with-freetype --with-gstreamer --without-x
  --without-dbus --without-krb5 --without-netapi --without-pulse --without-sane --without-udev --without-usb
  --without-v4l2 --without-wayland --disable-tests
)
# The pkg-config modules Wine's configure asks for to link winegstreamer, and the rpath winegstreamer.so needs to find
# the GStreamer libraries staged in lib/, two directories above it (build-gstreamer.sh gives them @rpath install names).
# Only winegstreamer.so links them, so only its link line gets the rpath, through configure's GSTREAMER_LIBS: an rpath
# in LDFLAGS would reach every module, and dyld lists every rpath it tried in the message of a failed dlopen.
readonly GSTREAMER_PC_MODULES=(gstreamer-1.0 gstreamer-video-1.0 gstreamer-audio-1.0 gstreamer-tag-1.0)
readonly GSTREAMER_RPATH="@loader_path/../.."
# Compiler flags for Wine's Windows (PE) code, as Proton builds it. Rosetta translates x87 floating point far more
# slowly than SSE, and i686 defaults to x87: FAudio's mixer then ran slower than real time and games crackled.
# -mstackrealign keeps SSE spills safe in 32-bit code called with Windows' 4-byte stack alignment.
readonly PE_CFLAGS_I386="-g -O2 -mstackrealign -march=nocona -mtune=core-avx2 -mfpmath=sse"
readonly PE_CFLAGS_X86_64="-g -O2 -march=nocona -mtune=core-avx2 -mfpmath=sse"

VARIANT=cx
CLEAN=0
# Set by select_variant.
DIST="" WINE_SRC="" WINE_BUILD="" PATCH_DIR="" WINE_DEP="" WINE_TARBALL="" TOOL_VDF="" WINE_TARBALL_SHA="" WINE_STAMP=""

usage() {
  comment_block <<'EOF'
Gluon build script. Builds Wine from CodeWeavers' public LGPL source (x86_64, run under Rosetta 2), stages graphics backends,
Steam integration and test samples into dist/gluon/.

Usage: ./scripts/build.sh [--wine=cx|upstream] [--clean] [--help]
  --wine=cx        (default) CodeWeavers LGPL Wine 26.3.0 -> dist/gluon ("Gluon")
  --wine=upstream  upstream WineHQ wine-11.0 (+ patches/wine-upstream) -> dist/gluon-wine11 ("Gluon (Wine 11)")
  --clean          remove the selected variant's build dir and dist before building

This script never installs host packages. If a tool is missing it prints what is needed and exits.
EOF
}

parse_args() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --help | -h) usage; exit 0 ;;
      --wine=cx) VARIANT=cx ;;
      --wine=upstream) VARIANT=upstream ;;
      --clean) CLEAN=1 ;;
      *) unknown_argument "$arg" ;;
    esac
  done
}

# Sets the per-variant paths; DIST, WINE_SRC and WINE_BUILD are consumed by build-wine-libs.sh, stage-graphics.sh,
# stage-wine-addons.sh and build-steam.sh, which is why they are exported.
select_variant() {
  if [[ "$VARIANT" == cx ]]; then
    DIST="$ROOT/dist/gluon"
    WINE_SRC="$ROOT/third_party/wine-cx"
    WINE_BUILD="$BUILD/wine-cx"
    PATCH_DIR="$ROOT/patches/wine-cx"
    WINE_DEP=wine-cx
    WINE_TARBALL="$BUILD/dl/wine-cx-$("$DEPS" get wine-cx version).tar.gz"
    TOOL_VDF="$ROOT/manifests/compatibilitytool.vdf"
  else
    DIST="$ROOT/dist/gluon-wine11"
    WINE_SRC="$ROOT/third_party/wine"
    WINE_BUILD="$BUILD/wine-upstream"
    PATCH_DIR="$ROOT/patches/wine-upstream"
    WINE_DEP=wine-upstream
    WINE_TARBALL="$BUILD/dl/wine-$("$DEPS" get wine-upstream version).tar.xz"
    TOOL_VDF="$ROOT/manifests/compatibilitytool-wine11.vdf"
  fi
  WINE_TARBALL_SHA="$("$DEPS" get "$WINE_DEP" sha256)"
  WINE_STAMP="$DIST/.gluon-wine-stamp"
  export DIST WINE_SRC WINE_BUILD VARIANT
}

check_prerequisites() {
  local missing="" tool
  for tool in x86_64-w64-mingw32-gcc i686-w64-mingw32-gcc bison flex pkg-config make clang meson ninja nasm; do
    command -v "$tool" >/dev/null || missing="$missing $tool"
  done
  [[ -z "$missing" ]] || die "missing tools:$missing (ask the user to approve installing them; see docs/STATUS.md)"
  arch -x86_64 /usr/bin/true 2>/dev/null || die "Rosetta 2 is not available"
  require_tool patch "missing tool: patch"
}

# Stamps hash file contents by relative path, so they do not change when the checkout moves.
source_stamp() {
  local id="$1" sha="$2" patch_dir="$3" patches_sha
  patches_sha="$(cd "$patch_dir" && shasum -a 256 ./*.patch | shasum -a 256 | cut -d' ' -f1)"
  printf '%s+%s+%s\n' "$id" "$sha" "$patches_sha"
}

lsteamclient_source_stamp() {
  local ver sha
  ver="$("$DEPS" get proton-lsteamclient version)"
  sha="$("$DEPS" get proton-lsteamclient sha256)"
  source_stamp "$ver" "$sha" "$ROOT/patches/lsteamclient"
}

# Everything that decides what Wine is configured and built from. A Wine built for another macOS, with other configure
# arguments, other PE compiler flags or against other x86_64 libraries is rebuilt from a fresh tree.
wine_stamp() {
  local configured
  configured="$({
    printf '%s\n' "${WINE_CONFIGURE_ARGS[@]}" "$PE_CFLAGS_I386" "$PE_CFLAGS_X86_64" "$GSTREAMER_RPATH"
    cat "$WINE_LIBS_PREFIX/.gluon-stamp" "$GSTREAMER_PREFIX/.gluon-stamp"
  } | shasum -a 256 | cut -d' ' -f1)"
  source_stamp "$VARIANT+macos$MACOSX_DEPLOYMENT_TARGET+$configured" "$WINE_TARBALL_SHA" "$PATCH_DIR"
}

sync_lsteamclient_source() {
  [[ -d "$WINE_SRC" ]] || return 0
  local stamp stamp_file
  stamp="$(lsteamclient_source_stamp)"
  stamp_file="$WINE_SRC/dlls/lsteamclient/.gluon-stamp"
  if [[ "$(cat "$stamp_file" 2>/dev/null || true)" == "$stamp" ]]; then
    return 0
  fi
  run_logged "$LOGS/lsteamclient-prepare.log" \
    "lsteamclient prepare failed, see build/logs/lsteamclient-prepare.log" \
    "$ROOT/scripts/prepare-lsteamclient.sh"
  printf '%s\n' "$stamp" >"$stamp_file"
  # The copied sources keep their archive times, so make cannot see they changed: drop what was built from them.
  rm -rf "$BUILD/lsteamclient-unix-$(basename "$WINE_BUILD")"
  rm -f "$WINE_BUILD/dlls/lsteamclient/i386-windows/lsteamclient.dll" \
        "$WINE_BUILD/dlls/lsteamclient/x86_64-windows/lsteamclient.dll"
}

# Extracts the pinned Wine source and applies the patches, unless the tree already matches the pins.
# The CodeWeavers tarball is the CrossOver source drop: only its sources/wine tree is used and no CrossOver product
# binaries are ever downloaded. The upstream one is the plain WineHQ release tarball.
prepare_wine_source() {
  local stamp="$1" p
  if [[ "$(cat "$WINE_SRC/.gluon-stamp" 2>/dev/null || true)" == "$stamp" ]]; then
    return 0 # same pins: keep the tree and build/, so make resumes an interrupted build
  fi
  "$DEPS" fetch "$WINE_DEP" "$WINE_TARBALL" >/dev/null
  log "Extracting Wine source and applying patches/wine-$VARIANT/"
  rm -rf "$WINE_SRC" "$WINE_BUILD" "$DIST/bin/wine" "$WINE_STAMP"
  mkdir -p "$WINE_SRC"
  if [[ "$VARIANT" == cx ]]; then
    tar -xzf "$WINE_TARBALL" -C "$WINE_SRC" --strip-components=2 sources/wine
  else
    tar -xJf "$WINE_TARBALL" -C "$WINE_SRC" --strip-components=1
  fi
  for p in "$PATCH_DIR"/*.patch; do
    patch -p1 -d "$WINE_SRC" -s <"$p" || die "patch failed: $p"
  done
  sync_lsteamclient_source
  printf '%s\n' "$stamp" >"$WINE_SRC/.gluon-stamp"
}

# The x86_64 libraries Wine dlopens (TLS, fonts) and the GStreamer media backend winegstreamer links against;
# configure_wine points pkg-config at them.
build_wine_libs() {
  log "Building the x86_64 libraries Wine loads (logs: build/logs/{nettle,gnutls,freetype}.log)"
  "$ROOT/scripts/build-wine-libs.sh" >/dev/null || die "wine libraries build failed, see build/logs/"
  log "Building GStreamer (logs: build/logs/{glib,gstreamer,gst-*,ffmpeg}.log)"
  "$ROOT/scripts/build-gstreamer.sh" >/dev/null || die "GStreamer build failed, see build/logs/"
}

configure_wine() {
  [[ ! -f Makefile ]] || return 0
  local pc="$WINE_LIBS_PREFIX/lib/pkgconfig:$GSTREAMER_PREFIX/lib/pkgconfig" gstreamer_libs
  export PKG_CONFIG_PATH="$pc${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
  gstreamer_libs="$(pkg-config --libs "${GSTREAMER_PC_MODULES[@]}") -Wl,-rpath,$GSTREAMER_RPATH"
  log "Configuring Wine (log: build/logs/wine-$VARIANT-configure.log)"
  run_logged "$LOGS/wine-$VARIANT-configure.log" \
    "configure failed, see build/logs/wine-$VARIANT-configure.log" \
    "$WINE_SRC/configure" --prefix="$DIST" "${WINE_CONFIGURE_ARGS[@]}" \
    CC="clang -arch x86_64" CXX="clang++ -arch x86_64" \
    i386_CFLAGS="$PE_CFLAGS_I386" x86_64_CFLAGS="$PE_CFLAGS_X86_64" GSTREAMER_LIBS="$gstreamer_libs"
}

# Two stamps for two facts: the source tree in $WINE_SRC matches the pins (written once it is extracted and
# patched), and $DIST holds a Wine installed from them (written after `make install`). A changed tarball or patch
# gives a fresh tree; a build that failed or was interrupted resumes on the same tree.
build_wine() {
  local stamp
  build_wine_libs
  stamp="$(wine_stamp)"
  if [[ -x "$DIST/bin/wine" && "$(cat "$WINE_STAMP" 2>/dev/null || true)" == "$stamp" ]]; then
    return 0
  fi
  prepare_wine_source "$stamp"
  mkdir -p "$WINE_BUILD"
  cd "$WINE_BUILD"
  configure_wine
  log "Building Wine (log: build/logs/wine-$VARIANT-build.log)"
  run_logged "$LOGS/wine-$VARIANT-build.log" \
    "wine build failed, see build/logs/wine-$VARIANT-build.log" make -j"$JOBS"
  run_logged "$LOGS/wine-$VARIANT-install.log" "wine install failed" make install
  printf '%s\n' "$stamp" >"$WINE_STAMP"
  cd "$ROOT"
}

# Graphics backends, Wine Mono and Gecko, Steam integration and the test samples.
stage_components() {
  "$ROOT/scripts/stage-graphics.sh"
  "$ROOT/scripts/stage-wine-addons.sh"
  "$ROOT/scripts/build-steam.sh"
  "$ROOT/scripts/build-samples.sh"
}

# The Swift launcher is built from source on every run: it is not part of the prebuilt-runtime hash.
install_launcher_and_manifests() {
  "$ROOT/scripts/install-launcher.sh" "$DIST" # dist/gluon/gluon + scripts/gluon-setup
  install -m 644 "$TOOL_VDF" "$DIST/compatibilitytool.vdf"
  install -m 644 "$ROOT/manifests/toolmanifest.vdf" "$DIST/toolmanifest.vdf"
  mkdir -p "$DIST/share/gluon"
  echo "$VARIANT" >"$DIST/share/gluon/variant"
}

# Removes the selected variant's Wine build, its dist and what the native components built (one build/<component>
# directory per component with a Makefile, and the lsteamclient objects of this variant).
clean_variant() {
  local makefile
  rm -rf "$WINE_BUILD" "$DIST" "$BUILD"/lsteamclient-unix-"$(basename "$WINE_BUILD")"
  for makefile in "$ROOT"/components/*/Makefile; do
    rm -rf "${BUILD:?}/$(basename "$(dirname "$makefile")")"
  done
  rm -f "$WINE_SRC/.gluon-stamp" "$WINE_SRC/dlls/lsteamclient/.gluon-stamp"
}

main() {
  parse_args "$@"
  select_variant
  [[ "$CLEAN" == 0 ]] || clean_variant
  mkdir -p "$LOGS" "$DIST" "$BUILD/dl"
  use_homebrew_bison_flex
  check_prerequisites
  # Everything built below, Wine included, targets Gluon's minimum macOS (components/native.mk).
  MACOSX_DEPLOYMENT_TARGET="$(min_macos)"
  export MACOSX_DEPLOYMENT_TARGET
  build_wine
  sync_lsteamclient_source
  stage_components
  install_launcher_and_manifests
  log "Done: $DIST (wine variant: $VARIANT)"
}

main "$@"
