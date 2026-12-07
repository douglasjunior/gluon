#!/bin/bash
# Builds the Gluon enabler dylib, lsteamclient (PE + Unix) and gluon_bridge.exe into dist/gluon/ (or $DIST).
# DIST, WINE_SRC and WINE_BUILD may be set by build.sh to target another Wine variant.
#
# Usage: scripts/build-steam.sh
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
# shellcheck source=lib/enabler-sources.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/enabler-sources.sh"

readonly DIST="${DIST:-$ROOT/dist/gluon}"
readonly OUT="$DIST/lib"
readonly WINE_SRC="${WINE_SRC:-$ROOT/third_party/wine-cx}"
readonly WINE_BUILD="${WINE_BUILD:-$ROOT/build/wine-cx}"
readonly MIN_MACOS=15.0
JOBS="$(cpu_count)"
readonly JOBS

# Universal arm64 + x86_64 dylib from one source file:
#   build_universal_dylib <build dir name> <output dylib name> <source> <clang flags...>
build_universal_dylib() {
  local build_name="$1" dylib="$2" src="$3" arch
  local tmp="$ROOT/build/$build_name"
  shift 3
  mkdir -p "$tmp"
  for arch in arm64 x86_64; do
    clang -arch "$arch" "$@" -o "$tmp/$arch.dylib" "$src"
  done
  lipo -create "$tmp/arm64.dylib" "$tmp/x86_64.dylib" -output "$OUT/$dylib"
  codesign -f -s - "$OUT/$dylib" >/dev/null 2>&1
}

# Dobby is its own submodule (third_party/dobby); build its static library for arm64 directly.
build_dobby() {
  local dobby_src="$ROOT/third_party/dobby"
  local dobby_build="$ROOT/build/dobby-arm64"
  [[ -f "$dobby_src/CMakeLists.txt" ]] || die "third_party/dobby missing (run: git submodule update --init)"
  if [[ ! -f "$dobby_build/libdobby.a" ]]; then
    cmake -S "$dobby_src" -B "$dobby_build" \
      -DCMAKE_OSX_ARCHITECTURES=arm64 \
      -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_MACOS" \
      -DCMAKE_BUILD_TYPE=Release \
      -DDOBBY_GENERATE_SHARED=OFF \
      -DDOBBY_DEBUG=OFF >/dev/null
    cmake --build "$dobby_build" --target dobby_static -j"$JOBS" >/dev/null
  fi
}

# 1. Enabler dylib (arm64, C with Dobby).
build_enabler() {
  log "enabler"
  build_dobby
  local dobby_build="$ROOT/build/dobby-arm64"
  local srcs=() f
  for f in "${ENABLER_PURE_SOURCES[@]}" "${ENABLER_RUNTIME_SOURCES[@]}"; do
    srcs+=("$ROOT/$f")
  done
  clang -arch arm64 -mmacosx-version-min="$MIN_MACOS" -dynamiclib -O2 -Wall -Wextra -Werror \
    -fvisibility=hidden -Wl,-exported_symbols_list,/dev/null \
    -install_name @rpath/libgluon_enabler.dylib \
    -I"$ROOT/third_party/dobby/include" \
    -I"$ROOT/components/enabler" \
    -I"$ROOT/components/shared" \
    -o "$OUT/libgluon_enabler.dylib" \
    "${srcs[@]}" \
    "$dobby_build/libdobby.a" -lc++
  codesign -f -s - "$OUT/libgluon_enabler.dylib" >/dev/null 2>&1
  mkdir -p "$DIST/share/gluon/anchors"
  cp -f "$ROOT/components/enabler/anchors/"*.json "$DIST/share/gluon/anchors/"
}

# 1b. Overlay shim (universal): lets Valve's overlay hooks see D3DMetal 4 / HDR frames.
# lsteamclient dlopens it via GLUON_OVERLAY_SHIM.
build_overlay_shim() {
  log "overlay shim"
  local tmp="$ROOT/build/overlay-shim" arch
  mkdir -p "$tmp"
  for arch in arm64 x86_64; do
    clang -arch "$arch" -mmacosx-version-min="$MIN_MACOS" -Werror=unguarded-availability-new \
      -dynamiclib -fobjc-arc -O2 -Wall -Wextra \
      -install_name @rpath/libgluon_overlay_shim.dylib \
      -framework Metal -framework QuartzCore -framework AppKit -framework OpenGL \
      -framework CoreGraphics -framework CoreFoundation -framework Foundation \
      -o "$tmp/$arch.dylib" \
      "$ROOT/components/overlay-shim/"*.c "$ROOT/components/overlay-shim/"*.m
  done
  lipo -create "$tmp/arm64.dylib" "$tmp/x86_64.dylib" -output "$OUT/libgluon_overlay_shim.dylib"
  codesign -f -s - "$OUT/libgluon_overlay_shim.dylib" >/dev/null 2>&1
}

# 1c. Overlay GL fix: Valve's overlay streams its vertex data with thousands of tiny glBufferSubData calls per
# frame; on Apple's Metal-backed OpenGL each forces a command-buffer submit (fps decay on GL/wined3d titles).
# The launcher appends this library to STEAM_DYLD_INSERT_LIBRARIES; it rebinds the overlay's dlsym import.
build_overlay_glfix() {
  log "overlay glfix"
  build_universal_dylib overlay-glfix libgluon_overlay_glfix.dylib "$ROOT/components/overlay-glfix/overlay_glfix.c" \
    -mmacosx-version-min="$MIN_MACOS" -dynamiclib -O2 -Wall -Wextra -install_name @rpath/libgluon_overlay_glfix.dylib
}

# 2a. lsteamclient PE DLLs. The tree is copied into the Wine source by scripts/prepare-lsteamclient.sh before configure.
# Always refreshed: `make install` may have put its own copy there.
build_lsteamclient_pe() {
  log "lsteamclient (PE)"
  make -C "$WINE_BUILD" -j"$JOBS" \
    dlls/lsteamclient/i386-windows/lsteamclient.dll \
    dlls/lsteamclient/x86_64-windows/lsteamclient.dll >/dev/null
  cp -f "$WINE_BUILD/dlls/lsteamclient/i386-windows/lsteamclient.dll" "$OUT/wine/i386-windows/lsteamclient.dll"
  cp -f "$WINE_BUILD/dlls/lsteamclient/x86_64-windows/lsteamclient.dll" "$OUT/wine/x86_64-windows/lsteamclient.dll"
  # Games' steam_api loads "steamclient64.dll"/"steamclient.dll"; serve them as builtin aliases of lsteamclient.
  cp -f "$OUT/wine/x86_64-windows/lsteamclient.dll" "$OUT/wine/x86_64-windows/steamclient64.dll"
  cp -f "$OUT/wine/i386-windows/lsteamclient.dll" "$OUT/wine/i386-windows/steamclient.dll"
}

# 2b. lsteamclient.so (x86_64 Unix side). `make install` leaves a ~4 KB stub; only a real build is large.
build_lsteamclient_unix() {
  local lsc_tree lsc_obj cpps objs
  lsc_tree="$("$ROOT/scripts/prepare-lsteamclient.sh" --print-tree)"
  if [[ "$(stat -f%z "$OUT/wine/x86_64-unix/lsteamclient.so" 2>/dev/null || echo 0)" -ge 100000 ]]; then
    return 0
  fi
  log "lsteamclient (unix x86_64)"
  lsc_obj="$ROOT/build/lsteamclient-unix-$(basename "$WINE_BUILD")"
  mkdir -p "$lsc_obj"
  cpps="$(sed -n 's/^[[:space:]]*\([A-Za-z0-9_]*\.cpp\)[[:space:]]*\\*$/\1/p' "$lsc_tree/Makefile.in")"
  # CXXFLAGS and LSC_OBJ are read by the `sh -c` children of xargs below.
  export CXXFLAGS="-arch x86_64 -mmacosx-version-min=$MIN_MACOS -I$WINE_BUILD/dlls/lsteamclient -I$WINE_SRC/dlls/lsteamclient -I$WINE_BUILD/include -I$WINE_SRC/include -D__WINESRC__ -DSTEAM_API_EXPORTS -Dprivate=public -Dprotected=public -DWINE_UNIX_LIB -DWINE_NO_INLINE_STRING -Wno-pragma-pack -fPIC -fasynchronous-unwind-tables -O2"
  export LSC_OBJ="$lsc_obj" WINE_SRC
  echo "$cpps" | xargs -P "$JOBS" -n 1 sh -c 'clang++ $CXXFLAGS -c -o "$LSC_OBJ/$1.o" "$WINE_SRC/dlls/lsteamclient/$1"' _
  # lstrlenW/lstrcpynA are undefined in the .so with WINE_NO_INLINE_STRING; provide them.
  clang -arch x86_64 -mmacosx-version-min="$MIN_MACOS" -I"$WINE_BUILD/include" -I"$WINE_SRC/include" \
    -D__WINESRC__ -DWINE_UNIX_LIB -fPIC -O2 -c -o "$lsc_obj/gluon_compat.o" \
    "$ROOT/components/lsteamclient-compat/compat.c"
  objs="$(echo "$cpps" | sed "s|^|$lsc_obj/|; s|\$|.o|" | tr '\n' ' ')$lsc_obj/gluon_compat.o"
  # shellcheck disable=SC2086 # $objs is a space-separated file list
  clang++ -arch x86_64 -mmacosx-version-min="$MIN_MACOS" -dynamiclib -install_name @rpath/lsteamclient.so \
    -Wl,-rpath,@loader_path/ -o "$OUT/wine/x86_64-unix/lsteamclient.so" \
    $objs "$WINE_BUILD/dlls/ntdll/ntdll.so" -Wl,-undefined,dynamic_lookup
}

build_lsteamclient() {
  build_lsteamclient_pe
  build_lsteamclient_unix
  ln -sf lsteamclient.so "$OUT/wine/x86_64-unix/steamclient64.so"
}

# 3. gluon_bridge.exe (live ActiveProcess PID bridge for Steamworks).
build_gluon_bridge() {
  log "gluon_bridge"
  x86_64-w64-mingw32-gcc -O2 -Wall -municode -mwindows \
    -o "$OUT/wine/x86_64-windows/gluon_bridge.exe" \
    "$ROOT/components/steam-shim/gluon_bridge.c" -ladvapi32
}

main() {
  use_homebrew_bison_flex
  mkdir -p "$OUT"
  build_enabler
  build_overlay_shim
  build_overlay_glfix
  if [[ ! -d "$WINE_BUILD" ]]; then
    warn "$WINE_BUILD missing, skipping lsteamclient/gluon_bridge"
    return 0
  fi
  build_lsteamclient
  build_gluon_bridge
}

main "$@"
