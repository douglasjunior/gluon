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
readonly MIN_MACOS=15.0
JOBS="$(cpu_count)"
readonly JOBS

# Dobby is its own submodule (third_party/dobby); build its static library for arm64 directly.
build_dobby() {
  local dobby_src="$ROOT/third_party/dobby"
  local dobby_build="$ROOT/build/dobby-arm64"
  local dobby_commit stamp
  [[ -f "$dobby_src/CMakeLists.txt" ]] || die "third_party/dobby missing (run: git submodule update --init)"
  dobby_commit="$(git -C "$dobby_src" rev-parse HEAD 2>/dev/null)" || die "cannot read third_party/dobby commit"
  [[ -n "$dobby_commit" ]] || die "cannot read third_party/dobby commit"
  stamp="${dobby_commit}+macos=${MIN_MACOS}+Release"
  if [[ -f "$dobby_build/libdobby.a" && "$(cat "$dobby_build/.gluon-stamp" 2>/dev/null || true)" == "$stamp" ]]; then
    return 0
  fi
  rm -rf "$dobby_build"
  cmake -S "$dobby_src" -B "$dobby_build" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_MACOS" \
    -DCMAKE_BUILD_TYPE=Release \
    -DDOBBY_GENERATE_SHARED=OFF \
    -DDOBBY_DEBUG=OFF >/dev/null
  cmake --build "$dobby_build" --target dobby_static -j"$JOBS" >/dev/null
  printf '%s\n' "$stamp" >"$dobby_build/.gluon-stamp"
}

# 1. Enabler dylib (arm64, C with Dobby).
build_enabler() {
  log "enabler"
  build_dobby
  make -C "$ROOT/components/enabler" all ROOT="$ROOT" DIST="$DIST" OUT="$OUT" MIN_MACOS="$MIN_MACOS" >/dev/null
}

# 1b. Overlay shim (universal): lets Valve's overlay hooks see D3DMetal 4 / HDR frames.
# lsteamclient dlopens it via GLUON_OVERLAY_SHIM.
build_overlay_shim() {
  log "overlay shim"
  make -C "$ROOT/components/overlay-shim" all ROOT="$ROOT" OUT="$OUT" MIN_MACOS="$MIN_MACOS" >/dev/null
}

# 1c. Overlay GL fix: Valve's overlay streams its vertex data with thousands of tiny glBufferSubData calls per
# frame; on Apple's Metal-backed OpenGL each forces a command-buffer submit (fps decay on GL/wined3d titles).
build_overlay_glfix() {
  log "overlay glfix"
  make -C "$ROOT/components/overlay-glfix" all ROOT="$ROOT" OUT="$OUT" MIN_MACOS="$MIN_MACOS" >/dev/null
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
  cp -f "$OUT/wine/x86_64-windows/lsteamclient.dll" "$OUT/wine/x86_64-windows/steamclient64.dll"
  cp -f "$OUT/wine/i386-windows/lsteamclient.dll" "$OUT/wine/i386-windows/steamclient.dll"
}

lsteamclient_unix_stamp() {
  local commit="$1" cxxflags="$2"
  {
    printf 'commit=%s\nflags=%s\n' "$commit" "$cxxflags"
    shasum -a 256 "$ROOT/patches/lsteamclient/"*.patch \
      "$ROOT/components/lsteamclient-compat/"*.c \
      "$ROOT/components/shared/gluon_status_jsonl.h"
  } | shasum -a 256 | cut -d' ' -f1
}

# 2b. lsteamclient.so (x86_64 Unix side). Rebuilds whenever inputs or output sha256 change.
build_lsteamclient_unix() {
  local lsc_tree lsc_obj cpps objs commit cxxflags input_stamp out_so cached_stamp out_sha
  lsc_tree="$("$ROOT/scripts/prepare-lsteamclient.sh" --print-tree)"
  commit="$("$ROOT/scripts/deps.sh" get proton-lsteamclient version)"
  lsc_obj="$ROOT/build/lsteamclient-unix-$(basename "$WINE_BUILD")"
  out_so="$OUT/wine/x86_64-unix/lsteamclient.so"
  cxxflags="-arch x86_64 -mmacosx-version-min=$MIN_MACOS -I$WINE_BUILD/dlls/lsteamclient -I$WINE_SRC/dlls/lsteamclient -I$WINE_BUILD/include -I$WINE_SRC/include -D__WINESRC__ -DSTEAM_API_EXPORTS -Dprivate=public -Dprotected=public -DWINE_UNIX_LIB -DWINE_NO_INLINE_STRING -Wno-pragma-pack -fPIC -fasynchronous-unwind-tables -O2"
  input_stamp="$(lsteamclient_unix_stamp "$commit" "$cxxflags")"

  if [[ -f "$out_so" && -f "$lsc_obj/.gluon-stamp" ]]; then
    cached_stamp="$(cat "$lsc_obj/.gluon-stamp" 2>/dev/null || true)"
    out_sha="$(sha256_file "$out_so")"
    if [[ "$cached_stamp" == "${input_stamp}+${out_sha}" ]]; then
      return 0
    fi
  fi

  log "lsteamclient (unix x86_64)"
  rm -rf "$lsc_obj"
  mkdir -p "$lsc_obj"
  [[ -f "$lsc_tree/.gluon-cpp-sources.txt" ]] || die "missing $lsc_tree/.gluon-cpp-sources.txt (run prepare-lsteamclient.sh)"
  cpps="$(cat "$lsc_tree/.gluon-cpp-sources.txt")"
  # CXXFLAGS and LSC_OBJ are read by the `sh -c` children of xargs below.
  export CXXFLAGS="$cxxflags"
  export LSC_OBJ="$lsc_obj" WINE_SRC
  echo "$cpps" | xargs -P "$JOBS" -n 1 sh -c 'clang++ $CXXFLAGS -c -o "$LSC_OBJ/$1.o" "$WINE_SRC/dlls/lsteamclient/$1"' _
  local compat_obj_dir
  compat_obj_dir="$ROOT/build/lsteamclient-compat-$(basename "$WINE_BUILD")"
  make -C "$ROOT/components/lsteamclient-compat" all ROOT="$ROOT" MIN_MACOS="$MIN_MACOS" \
    BUILD_DIR="$compat_obj_dir" WINE_SRC="$WINE_SRC" WINE_BUILD="$WINE_BUILD" >/dev/null
  objs="$(echo "$cpps" | sed "s|^|$lsc_obj/|; s|\$|.o|" | tr '\n' ' ')$compat_obj_dir/gluon_compat.o $compat_obj_dir/gluon_status_report.o"
  # shellcheck disable=SC2086 # $objs is a space-separated file list
  clang++ -arch x86_64 -mmacosx-version-min="$MIN_MACOS" -dynamiclib -install_name @rpath/lsteamclient.so \
    -Wl,-rpath,@loader_path/ -o "$out_so" \
    $objs "$WINE_BUILD/dlls/ntdll/ntdll.so" -Wl,-undefined,dynamic_lookup
  printf '%s+%s\n' "$input_stamp" "$(sha256_file "$out_so")" >"$lsc_obj/.gluon-stamp"
}

build_lsteamclient() {
  build_lsteamclient_pe
  build_lsteamclient_unix
  ln -sf lsteamclient.so "$OUT/wine/x86_64-unix/steamclient64.so"
}

# 3. gluon_bridge.exe (live ActiveProcess PID bridge for Steamworks).
build_gluon_bridge() {
  log "gluon_bridge"
  make -C "$ROOT/components/steam-shim" all ROOT="$ROOT" OUT="$OUT/wine/x86_64-windows" >/dev/null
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
