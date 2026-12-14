#!/bin/bash
# Builds the Gluon enabler dylib, lsteamclient (PE + Unix) and gluon_bridge.exe into dist/gluon/ (or $DIST).
# DIST, WINE_SRC and WINE_BUILD may be set by build.sh to target another Wine variant.
#
# Usage: scripts/build-steam.sh
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly DIST="${DIST:-$ROOT/dist/gluon}"
readonly OUT="$DIST/lib"
readonly WINE_SRC="${WINE_SRC:-$ROOT/third_party/wine-cx}"
readonly WINE_BUILD="${WINE_BUILD:-$ROOT/build/wine-cx}"
MIN_MACOS="$(min_macos)"
readonly MIN_MACOS
JOBS="$(cpu_count)"
readonly JOBS

# Dobby is its own submodule (third_party/dobby); build its static library for arm64 directly.
readonly DOBBY_CMAKE_ARGS=(
  -DCMAKE_OSX_ARCHITECTURES=arm64 "-DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_MACOS" -DCMAKE_BUILD_TYPE=Release
  -DDOBBY_GENERATE_SHARED=OFF -DDOBBY_DEBUG=OFF
)

# The library is rebuilt when the Dobby commit or the CMake arguments change. Only libdobby.a is used, so the CMake
# files next to it, which name the checkout that configured them, do not stop another worktree from reusing the
# directory.
build_dobby() {
  local dobby_src="$ROOT/third_party/dobby"
  local dobby_build="$ROOT/build/dobby-arm64"
  local dobby_commit stamp
  [[ -f "$dobby_src/CMakeLists.txt" ]] || die "third_party/dobby missing (run: git submodule update --init)"
  dobby_commit="$(git -C "$dobby_src" rev-parse HEAD 2>/dev/null)" || die "cannot read third_party/dobby commit"
  stamp="$dobby_commit+$(printf '%s\n' "${DOBBY_CMAKE_ARGS[@]}" | shasum -a 256 | cut -d' ' -f1)"
  if stamp_matches "$dobby_build" "$stamp" || reuse_from_worktree "$stamp" "$dobby_build"; then
    return 0
  fi
  rm -rf "$dobby_build"
  cmake -S "$dobby_src" -B "$dobby_build" "${DOBBY_CMAKE_ARGS[@]}" >/dev/null
  cmake --build "$dobby_build" --target dobby_static -j"$JOBS" >/dev/null
  printf '%s\n' "$stamp" >"$dobby_build/.gluon-stamp"
}

# 1. Enabler dylib (arm64, C with Dobby).
build_enabler() {
  log "enabler"
  build_dobby
  make -C "$ROOT/components/enabler" all DIST="$DIST" OUT="$OUT" >/dev/null
}

# 1b. Overlay shim (universal): lets Valve's overlay hooks see D3DMetal 4 / HDR frames.
# The overlay loader dlopens it via GLUON_OVERLAY_SHIM.
build_overlay_shim() {
  log "overlay shim"
  make -C "$ROOT/components/overlay-shim" all OUT="$OUT" >/dev/null
}

# 1c. Overlay GL fix: Valve's overlay streams its vertex data with thousands of tiny glBufferSubData calls per
# frame; on Apple's Metal-backed OpenGL each forces a command-buffer submit (fps decay on GL/wined3d titles).
build_overlay_glfix() {
  log "overlay glfix"
  make -C "$ROOT/components/overlay-glfix" all OUT="$OUT" >/dev/null
}

# 1d. Overlay loader (universal): inserted into the game's process by gluon_bridge.exe, loads the overlay and the shim.
build_overlay_loader() {
  log "overlay loader"
  make -C "$ROOT/components/overlay-loader" all OUT="$OUT" >/dev/null
}

# 2a. lsteamclient PE DLLs. The tree is copied into the Wine source by scripts/prepare-lsteamclient.sh before configure.
# Always refreshed: `make install` may have put its own copy there.
build_lsteamclient_pe() {
  local pe64=x86_64-windows
  [[ "${GLUON_ARCH:-x86_64}" != arm64 ]] || pe64=aarch64-windows
  log "lsteamclient (PE)"
  make -C "$WINE_BUILD" -j"$JOBS" \
    "dlls/lsteamclient/i386-windows/lsteamclient.dll" \
    "dlls/lsteamclient/$pe64/lsteamclient.dll" >/dev/null
  cp -f "$WINE_BUILD/dlls/lsteamclient/i386-windows/lsteamclient.dll" "$OUT/wine/i386-windows/lsteamclient.dll"
  cp -f "$WINE_BUILD/dlls/lsteamclient/$pe64/lsteamclient.dll" "$OUT/wine/$pe64/lsteamclient.dll"
}

# 2b. lsteamclient.so (Unix side): components/lsteamclient/Makefile.
build_lsteamclient_unix() {
  local target_arch="${GLUON_ARCH:-x86_64}" unix_arch=x86_64
  [[ "$target_arch" != arm64 ]] || unix_arch=aarch64
  log "lsteamclient (unix $target_arch)"
  make -C "$ROOT/components/lsteamclient" -j"$JOBS" all \
    TARGET_ARCH="$target_arch" WINE_SRC="$WINE_SRC" WINE_BUILD="$WINE_BUILD" OUT="$OUT/wine/${unix_arch}-unix" >/dev/null
}

build_lsteamclient() {
  build_lsteamclient_pe
  build_lsteamclient_unix
}

# 3. gluon_bridge.exe (live ActiveProcess PID bridge for Steamworks).
build_gluon_bridge() {
  log "gluon_bridge"
  if [[ "${GLUON_ARCH:-x86_64}" == arm64 ]]; then
    make -C "$ROOT/components/steam-shim" all \
      MINGW_CC="$ROOT/build/llvm-mingw/bin/aarch64-w64-mingw32-clang" OUT="$OUT/wine/aarch64-windows" >/dev/null
  else
    make -C "$ROOT/components/steam-shim" all OUT="$OUT/wine/x86_64-windows" >/dev/null
  fi
}

main() {
  use_homebrew_bison_flex
  mkdir -p "$OUT"
  build_enabler
  build_overlay_shim
  build_overlay_glfix
  build_overlay_loader
  [[ -d "$WINE_BUILD" ]] || die "$WINE_BUILD is missing: lsteamclient and gluon_bridge need a Wine build (./scripts/build.sh)"
  build_lsteamclient
  build_gluon_bridge
}

main "$@"
