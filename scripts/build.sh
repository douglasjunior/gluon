#!/bin/bash
# Builds Wine from CodeWeavers' public LGPL source (x86_64, run under Rosetta 2), stages the graphics backends, the
# Steam integration and the test samples into dist/gluon/.
#
# Usage: ./scripts/build.sh [--wine=cx|upstream] [--clean] [--help]
#
# This script never installs host packages. If a tool is missing it prints what is needed and exits.
set -euo pipefail

for _arg in "$@"; do
  [[ "$_arg" == --wine=arm64 ]] && GLUON_ARCH=arm64
done
unset _arg
export GLUON_ARCH

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly BUILD="$ROOT/build"
readonly LOGS="$LOGS_DIR"
readonly DEPS="$ROOT/scripts/deps.sh"
JOBS="$(cpu_count)"
readonly JOBS

# FreeType and GStreamer are required, so a configure that does not find them fails instead of building a Wine without
# fonts or without a media backend.
#
# The prefix is a placeholder, the same in every checkout, so the build tree does not name the checkout and another
# worktree can reuse it; `make install prefix=<dist>` installs into the real one. Wine finds its files relative to its
# own binaries, so the placeholder only ends up in fallback paths, as it does on every Mac the runtime is installed on.
readonly WINE_CONFIGURE_ARGS=(
  --prefix=/nonexistent/gluon "--enable-archs=i386,x86_64" --with-mingw --host=x86_64-apple-darwin --with-freetype
  --with-gstreamer --without-x --without-dbus --without-krb5 --without-netapi --without-pulse --without-sane
  --without-udev --without-usb --without-v4l2 --without-wayland --disable-tests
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
# wine_stamp, set by main once the libraries Wine is built against are.
WINE_TREE_STAMP=""

usage() {
  comment_block <<'EOF'
Gluon build script. Builds Wine from CodeWeavers' public LGPL source (x86_64, run under Rosetta 2), stages graphics backends,
Steam integration and test samples into dist/gluon/.

Usage: ./scripts/build.sh [--wine=cx|upstream|arm64] [--clean] [--help]
  --wine=cx        (default) CodeWeavers LGPL Wine 26.3.0 -> dist/gluon ("Gluon")
  --wine=upstream  upstream WineHQ wine-11.0 (+ patches/wine-upstream) -> dist/gluon-wine11 ("Gluon (Wine 11)")
  --wine=arm64     upstream WineHQ wine-12.0-rc2 (arm64ec+FEX) -> dist/gluon-arm64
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
      --wine=arm64) VARIANT=arm64 ;;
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
  elif [[ "$VARIANT" == arm64 ]]; then
    DIST="$ROOT/dist/gluon-arm64"
    WINE_SRC="$ROOT/third_party/wine-arm64"
    WINE_BUILD="$BUILD/wine-arm64"
    PATCH_DIR="$ROOT/patches/wine-arm64"
    WINE_DEP=wine-arm64
    WINE_TARBALL="$BUILD/dl/wine-$("$DEPS" get wine-arm64 version).tar.xz"
    TOOL_VDF="$ROOT/manifests/compatibilitytool-arm64.vdf"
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

# resolve_arm64_codesign_identity: prints the 40-char SHA-1 Developer ID identity from GLUON_SIGN_IDENTITY or
# APPLE_TEAM_ID, or "-" when neither is set.
resolve_arm64_codesign_identity() {
  local identity="${GLUON_SIGN_IDENTITY:-}" sha
  if [[ -z "$identity" && -n "${APPLE_TEAM_ID:-}" ]]; then
    identity="$(security find-identity -v -p codesigning 2>/dev/null | grep "Developer ID Application: .*($APPLE_TEAM_ID)" | head -1 | grep -Eo '[0-9A-F]{40}' | head -1 || true)"
  fi
  if [[ -z "$identity" ]]; then
    echo "-"
    return 0
  fi
  if [[ "$identity" != "-" && ! "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    sha="$(security find-identity -v -p codesigning 2>/dev/null | grep -F "$identity" | head -1 | grep -Eo '[0-9A-F]{40}' | head -1 || true)"
    [[ -z "$sha" ]] || identity="$sha"
  fi
  echo "$identity"
}

# Exposes only llvm-mingw's target-prefixed cross tools ahead of Homebrew's GNU mingw-w64 binutils, without
# shadowing bare macOS host tools (clang, clang++, strip). GNU i686-w64-mingw32-dlltool writes long-format
# import libraries that lld cannot delay-load, breaking 32-bit DLL init order.
use_llvm_mingw_cross_tools() {
  local bin="$BUILD/llvm-mingw-cross-bin" tool
  rm -rf "$bin"
  mkdir -p "$bin"
  for tool in "$BUILD/llvm-mingw/bin"/*-w64-mingw32-*; do
    [[ -e "$tool" ]] || continue
    ln -s "$tool" "$bin/$(basename "$tool")"
  done
  export PATH="$bin:$PATH"
}

check_prerequisites() {
  local missing="" tool
  local -a req_tools=(bison flex pkg-config make clang meson ninja nasm)
  if [[ "$VARIANT" == arm64 ]]; then
    if [[ "${GLUON_ALLOW_ADHOC_SIGN:-0}" != 1 ]]; then
      [[ "$(resolve_arm64_codesign_identity)" != "-" && -f "${GLUON_PROVISIONING_PROFILE:-}" ]] \
        || die "arm64 wine.app requires a Developer ID identity (APPLE_TEAM_ID or GLUON_SIGN_IDENTITY) and GLUON_PROVISIONING_PROFILE for 4 KB page mode (set GLUON_ALLOW_ADHOC_SIGN=1 to bypass for compile-only tests)"
    fi
    if [[ ! -x "$BUILD/llvm-mingw/bin/arm64ec-w64-mingw32-clang" ]]; then
      local archive
      archive="$("$DEPS" fetch llvm-mingw "$BUILD/dl/$("$DEPS" get llvm-mingw file)")"
      log "Extracting llvm-mingw into build/llvm-mingw"
      rm -rf "$BUILD/llvm-mingw"
      mkdir -p "$BUILD/llvm-mingw"
      tar -xJf "$archive" --strip-components=1 -C "$BUILD/llvm-mingw"
    fi
    use_llvm_mingw_cross_tools
    req_tools+=(arm64ec-w64-mingw32-clang aarch64-w64-mingw32-clang i686-w64-mingw32-clang x86_64-w64-mingw32-clang)
  else
    req_tools+=(x86_64-w64-mingw32-gcc i686-w64-mingw32-gcc)
    arch -x86_64 /usr/bin/true 2>/dev/null || die "Rosetta 2 is not available"
  fi
  for tool in "${req_tools[@]}"; do
    command -v "$tool" >/dev/null || missing="$missing $tool"
  done
  [[ -z "$missing" ]] || die "missing tools:$missing (ask the user to approve installing them; see docs/STATUS.md)"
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
  if [[ "$VARIANT" == arm64 ]]; then
    configured="$({
      printf '%s\n' "arm64ec,aarch64,i386" "--with-mingw=llvm-mingw" "llvm-mingw-cross-bin" "$("$DEPS" get llvm-mingw version)" "$GSTREAMER_RPATH"
      cat "$WINE_LIBS_PREFIX/.gluon-stamp" "$GSTREAMER_PREFIX/.gluon-stamp"
    } | shasum -a 256 | cut -d' ' -f1)"
  else
    configured="$({
      printf '%s\n' "${WINE_CONFIGURE_ARGS[@]}" "$PE_CFLAGS_I386" "$PE_CFLAGS_X86_64" "$GSTREAMER_RPATH"
      cat "$WINE_LIBS_PREFIX/.gluon-stamp" "$GSTREAMER_PREFIX/.gluon-stamp"
    } | shasum -a 256 | cut -d' ' -f1)"
  fi
  source_stamp "$VARIANT+macos$MACOSX_DEPLOYMENT_TARGET+$configured" "$WINE_TARBALL_SHA" "$PATCH_DIR"
}

# Drops what components/lsteamclient compiled from the Wine tree. Its objects are newer than every file of a tree that
# was just put in place (copied sources keep their archive times, a reused tree the other worktree's), so make would
# keep objects built from the tree that was replaced.
drop_lsteamclient_unix_objects() {
  rm -rf "$BUILD/lsteamclient-unix-$(basename "$WINE_BUILD")"
}

sync_lsteamclient_source() {
  [[ -d "$WINE_SRC" ]] || return 0
  local stamp stamp_file
  stamp="$(lsteamclient_source_stamp)"
  stamp_file="$WINE_SRC/dlls/lsteamclient/.gluon-stamp"
  if stamp_matches "$WINE_SRC/dlls/lsteamclient" "$stamp"; then
    return 0
  fi
  run_logged "$LOGS/lsteamclient-prepare.log" \
    "lsteamclient prepare failed, see build/logs/lsteamclient-prepare.log" \
    "$ROOT/scripts/prepare-lsteamclient.sh"
  printf '%s\n' "$stamp" >"$stamp_file"
  drop_lsteamclient_unix_objects
  rm -f "$WINE_BUILD/dlls/lsteamclient/i386-windows/lsteamclient.dll" \
        "$WINE_BUILD/dlls/lsteamclient/x86_64-windows/lsteamclient.dll" \
        "$WINE_BUILD/dlls/lsteamclient/aarch64-windows/lsteamclient.dll"
}

# Extracts the pinned Wine source and applies the patches, unless the tree already matches the pins.
# The CodeWeavers tarball is the CrossOver source drop: only its sources/wine tree is used and no CrossOver product
# binaries are ever downloaded. The upstream one is the plain WineHQ release tarball.
prepare_wine_source() {
  local stamp="$1" p
  if stamp_matches "$WINE_SRC" "$stamp"; then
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

# The libraries Wine dlopens (TLS, fonts) and the GStreamer media backend winegstreamer links against;
# configure_wine points pkg-config at them.
build_wine_libs() {
  log "Building the $GLUON_ARCH libraries Wine loads (logs: build/logs/{nettle,gnutls,freetype}.log)"
  "$ROOT/scripts/build-wine-libs.sh" >/dev/null || die "wine libraries build failed, see build/logs/"
  log "Building GStreamer ($GLUON_ARCH, logs: build/logs/{glib,gstreamer,gst-*,ffmpeg}.log)"
  "$ROOT/scripts/build-gstreamer.sh" >/dev/null || die "GStreamer build failed, see build/logs/"
}

# from_wine_build <path>: a path inside the checkout, relative to $WINE_BUILD (build/<variant>, two levels below the
# root), as configure and the compiler see it from there.
from_wine_build() {
  printf '../../%s\n' "${1#"$ROOT"/}"
}

# Runs in $WINE_BUILD. Configure is called through a relative path and finds the prefixes through relative pkg-config
# directories (their .pc files locate themselves, see build-prefix.sh), so the paths written into the build tree are
# relative too.
configure_wine() {
  [[ ! -f Makefile ]] || return 0
  local pc gstreamer_libs
  pc="$(from_wine_build "$WINE_LIBS_PREFIX")/lib/pkgconfig:$(from_wine_build "$GSTREAMER_PREFIX")/lib/pkgconfig"
  gstreamer_libs="$(PKG_CONFIG_PATH="$pc" pkg-config --libs "${GSTREAMER_PC_MODULES[@]}") -Wl,-rpath,$GSTREAMER_RPATH"
  if [[ "$VARIANT" == arm64 ]]; then
    local profile="${GLUON_PROVISIONING_PROFILE:-}" identity
    identity="$(resolve_arm64_codesign_identity)"
    if [[ "$identity" == "-" ]]; then
      warn "GLUON_SIGN_IDENTITY/APPLE_TEAM_ID not set; ad-hoc signing wine.app (4 KB page mode requires Developer ID + GLUON_PROVISIONING_PROFILE)"
    fi
    [[ -n "$profile" ]] || warn "GLUON_PROVISIONING_PROFILE not set; wine.app will lack embedded.provisionprofile"
    log "Configuring Wine (log: build/logs/wine-$VARIANT-configure.log)"
    run_logged "$LOGS/wine-$VARIANT-configure.log" \
      "configure failed, see build/logs/wine-$VARIANT-configure.log" \
      env PKG_CONFIG_PATH="$pc" "$(from_wine_build "$WINE_SRC")/configure" \
      --prefix=/nonexistent/gluon --enable-archs=arm64ec,aarch64,i386 --with-mingw=llvm-mingw \
      --host=aarch64-apple-darwin --with-freetype --with-gstreamer \
      --without-x --without-dbus --without-krb5 --without-netapi --without-pulse --without-sane \
      --without-udev --without-usb --without-v4l2 --without-wayland --disable-tests \
      CC="clang -arch arm64" CXX="clang++ -arch arm64" GSTREAMER_LIBS="$gstreamer_libs" \
      ${profile:+PROVISIONING_PROFILE="$profile"} CODESIGN_IDENTITY="$identity"
    return 0
  fi
  log "Configuring Wine (log: build/logs/wine-$VARIANT-configure.log)"
  run_logged "$LOGS/wine-$VARIANT-configure.log" \
    "configure failed, see build/logs/wine-$VARIANT-configure.log" \
    env PKG_CONFIG_PATH="$pc" "$(from_wine_build "$WINE_SRC")/configure" "${WINE_CONFIGURE_ARGS[@]}" \
    CC="clang -arch x86_64" CXX="clang++ -arch x86_64" \
    i386_CFLAGS="$PE_CFLAGS_I386" x86_64_CFLAGS="$PE_CFLAGS_X86_64" GSTREAMER_LIBS="$gstreamer_libs"
}

# Another worktree may copy the build tree, so nothing in it may name this checkout. Checked on every build, not only
# after configure, so a tree that failed it once cannot go on to be built.
check_wine_build_relocatable() {
  if grep -q -F "$ROOT" "$WINE_BUILD/Makefile"; then
    die "$WINE_BUILD/Makefile names $ROOT: another worktree could not reuse the build tree"
  fi
}

# Other worktrees copy the Wine source and build trees only while $WINE_BUILD holds the stamp, so it holds none while a
# run of this script may write into them: `make`, `make install`, sync_lsteamclient_source and the lsteamclient steps
# of build-steam.sh. main removes it first and writes it back once the last of those steps is done.
unmark_wine_tree() {
  rm -f "$WINE_BUILD/.gluon-stamp"
}

mark_wine_tree_complete() {
  printf '%s\n' "$WINE_TREE_STAMP" >"$WINE_BUILD/.gluon-stamp"
}

# reuse_wine_tree: replaces the source and build trees with those of another worktree that finished building the same
# stamp. What components/lsteamclient compiled from the replaced tree is dropped.
reuse_wine_tree() {
  if reuse_from_worktree "$WINE_TREE_STAMP" "$WINE_SRC" "$WINE_BUILD"; then
    unmark_wine_tree
    drop_lsteamclient_unix_objects
  fi
}

# Wine's `make install` copies wine.app's files individually and leaves the outer bundle ad-hoc signed, so re-sign the
# installed bundle with Hardened Runtime and the provisioning profile when a Developer ID identity is available.
sign_arm64_wine_app() {
  local app="$DIST/lib/wine/aarch64-unix/wine.app" identity profile="${GLUON_PROVISIONING_PROFILE:-}"
  [[ -d "$app" ]] || return 0
  if [[ -n "$profile" && -f "$profile" ]]; then
    cp -f "$profile" "$app/Contents/embedded.provisionprofile"
  fi
  identity="$(resolve_arm64_codesign_identity)"
  [[ "$identity" != "-" ]] || return 0
  codesign --force --timestamp --options runtime \
    --entitlements "$WINE_SRC/loader/wine_arm64_entitlements.plist" \
    --sign "$identity" "$app" >/dev/null || die "codesign failed for $app"
}

# Three stamps for three facts, all the same wine_stamp: the source tree in $WINE_SRC matches the pins (written once
# it is extracted and patched), $WINE_BUILD holds a finished build of it (mark_wine_tree_complete), and $DIST holds a
# Wine installed from it (written after `make install`). A changed tarball or patch gives a fresh tree; a build that
# failed or was interrupted resumes on the same tree.
build_wine() {
  if [[ -x "$DIST/bin/wine" && "$(cat "$WINE_STAMP" 2>/dev/null || true)" == "$WINE_TREE_STAMP" ]]; then
    return 0
  fi
  reuse_wine_tree
  prepare_wine_source "$WINE_TREE_STAMP"
  mkdir -p "$WINE_BUILD"
  cd "$WINE_BUILD"
  configure_wine
  check_wine_build_relocatable
  log "Building Wine (log: build/logs/wine-$VARIANT-build.log)"
  run_logged "$LOGS/wine-$VARIANT-build.log" \
    "wine build failed, see build/logs/wine-$VARIANT-build.log" make -j"$JOBS"
  run_logged "$LOGS/wine-$VARIANT-install.log" "wine install failed" make install prefix="$DIST"
  if [[ "$VARIANT" == arm64 ]]; then
    sign_arm64_wine_app
  fi
  printf '%s\n' "$WINE_TREE_STAMP" >"$WINE_STAMP"
  cd "$ROOT"
}

# Graphics backends, Wine Mono and Gecko, Steam integration and the test samples.
stage_components() {
  if [[ "$VARIANT" == arm64 ]]; then
    "$ROOT/scripts/build-fex.sh"
  fi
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
  use_compiler_cache
  # Everything built below, Wine included, targets Gluon's minimum macOS (components/native.mk).
  MACOSX_DEPLOYMENT_TARGET="$(min_macos)"
  export MACOSX_DEPLOYMENT_TARGET
  build_wine_libs
  WINE_TREE_STAMP="$(wine_stamp)"
  unmark_wine_tree
  build_wine
  sync_lsteamclient_source
  stage_components
  mark_wine_tree_complete
  install_launcher_and_manifests
  log "Done: $DIST (wine variant: $VARIANT)"
}

main "$@"
