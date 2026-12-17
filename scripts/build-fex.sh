#!/usr/bin/env bash
# Builds FEX for the arm64 variant (libarm64ecfex.dll as xtajit64.dll, libwow64fex.dll as xtajit.dll, and the native
# arm64 Unix helpers) from the source scripts/prepare-fex.sh assembles, and stages it into
# dist/runtimes/arm64/lib/wine/aarch64-{windows,unix}/. Run by build.sh.
#
# Usage: scripts/build-fex.sh [--help]
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# shellcheck disable=SC2034 # read by die() in lib/common.sh
DIE_PREFIX="build-fex.sh"
use_variant arm64
readonly BUILD="$ROOT/build"
readonly DL="$BUILD/dl"
readonly DEPS="$ROOT/scripts/deps.sh"
readonly FEX_DARWIN="$BUILD/fex-darwin-repo"
readonly FEX_SRC="$BUILD/fex-src"
readonly FEX_BUILD="$BUILD/fex-build"
# The SBOM components the FEX build is made from.
readonly FEX_COMPONENTS=(fex-darwin fex fex-fmt fex-range-v3 fex-rpmalloc fex-unordered-dense fex-xxhash
  fex-cpp-optparse llvm-mingw)
JOBS="$(cpu_count)"
export JOBS
readonly JOBS
# The section alignment of FEX's DLLs: the 16 KB pages of macOS on Apple Silicon, which Wine maps PE sections with. It
# is the target's page size, fixed so the DLLs do not depend on the page size of the host that builds them.
readonly PE_SECTION_ALIGNMENT=16384

usage() {
  comment_block <<'EOF'
Builds FEX for the arm64 variant (libarm64ecfex.dll as xtajit64.dll, libwow64fex.dll as xtajit.dll, and the native
arm64 Unix helpers) from the source scripts/prepare-fex.sh assembles, and stages it into
dist/runtimes/arm64/lib/wine/aarch64-{windows,unix}/. Run by build.sh.

Usage: scripts/build-fex.sh [--help]
EOF
}

# Extracts the pinned FEX-darwin archive (its patch queue and provenance.json) into build/fex-darwin-repo, unless
# the directory was extracted from it.
ensure_fex_darwin() {
  local sha archive part="$FEX_DARWIN.part"
  sha="$("$DEPS" get fex-darwin sha256)"
  stamp_matches "$FEX_DARWIN" "$sha" && return 0
  archive="$("$DEPS" fetch fex-darwin "$DL/fex-darwin-$("$DEPS" get fex-darwin version).tar.gz")"
  log "Extracting FEX-darwin into build/fex-darwin-repo"
  rm -rf "$part"
  mkdir -p "$part"
  tar -xzf "$archive" --strip-components=1 -C "$part" || { rm -rf "$part"; die "could not extract $archive"; }
  printf '%s\n' "$sha" >"$part/.gluon-stamp"
  rm -rf "$FEX_DARWIN"
  mv "$part" "$FEX_DARWIN"
}

# Everything that decides the FEX build: the pinned archives and toolchain, the deployment target, Gluon's patches and
# the scripts that assemble and build it (this one holds the section alignment).
fex_stamp() {
  local patches_sha=""
  local -a patches=("$ROOT/patches/fex"/*.patch)
  if [[ -f "${patches[0]}" ]]; then
    patches_sha="$(cd "$ROOT/patches/fex" && LC_ALL=C shasum -a 256 ./*.patch | shasum -a 256 | cut -d' ' -f1)"
  fi
  printf '%s+%s+macos%s+%s\n' "$("$DEPS" hash "${FEX_COMPONENTS[@]}")" \
    "$(cat "${BASH_SOURCE[0]}" "$ROOT/scripts/prepare-fex.sh" | shasum -a 256 | cut -d' ' -f1)" \
    "$(min_macos)" "$patches_sha"
}

prepare_fex_source() {
  local stamp="$1"
  stamp_matches "$FEX_SRC" "$stamp" && return 0
  log "Preparing the FEX source in build/fex-src (log: build/logs/fex-prepare.log)"
  rm -rf "$FEX_BUILD"
  run_logged "$LOGS_DIR/fex-prepare.log" "FEX source preparation failed, see build/logs/fex-prepare.log" \
    "$ROOT/scripts/prepare-fex.sh" "$FEX_DARWIN" "$FEX_SRC"
  printf '%s\n' "$stamp" >"$FEX_SRC/.gluon-stamp"
}

# cmake_fex_dll <arm64ec|wow64> <mingw triple>: configures and builds FEX's Windows target, cross-compiled with
# llvm-mingw. The version and commit are given to CMake, which would otherwise ask git for them.
cmake_fex_dll() {
  local target="$1" triple="$2"
  cmake -S "$FEX_SRC" -B "$FEX_BUILD/build-$target" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_TOOLCHAIN_FILE="$FEX_SRC/Data/CMake/toolchain_mingw.cmake" \
    -DMINGW_TRIPLE="$triple" -DENABLE_LTO=OFF -DENABLE_ASSERTIONS=OFF \
    -DENABLE_JEMALLOC_GLIBC_ALLOC=OFF -DBUILD_TESTING=OFF \
    -DTUNE_ARCH=generic -DTUNE_CPU=none -DRANGES_NATIVE=OFF \
    -DOVERRIDE_VERSION="$(jq -r '.upstream.tag' "$FEX_DARWIN/Darwin/provenance.json")" \
    -DOVERRIDE_HASH="$("$DEPS" get fex version)" \
    -DCMAKE_SHARED_LINKER_FLAGS="-Wl,--section-alignment,$PE_SECTION_ALIGNMENT" \
    -DPython_EXECUTABLE="$(command -v python3)" \
    -DCMAKE_CXX_COMPILER_CLANG_SCAN_DEPS="$LLVM_MINGW/bin/clang-scan-deps"
  cmake --build "$FEX_BUILD/build-$target" --target "${target}fex" --parallel "$JOBS"
}

# cmake_fex_unixlib: the Unix helpers FEX's DLLs load through Wine's Unix call interface, built natively for arm64.
cmake_fex_unixlib() {
  cmake -S "$FEX_SRC/Source/Windows/UnixLib" -B "$FEX_BUILD/build-unix" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
    -DCMAKE_OSX_ARCHITECTURES=arm64 "-DCMAKE_OSX_DEPLOYMENT_TARGET=$(min_macos)"
  cmake --build "$FEX_BUILD/build-unix" --parallel "$JOBS"
}

build_fex() {
  local stamp="$1"
  stamp_matches "$FEX_BUILD" "$stamp" && return 0
  export PATH="$LLVM_MINGW/bin:$PATH"
  log "Building FEX (arm64ec, log: build/logs/fex-arm64ec.log)"
  run_logged "$LOGS_DIR/fex-arm64ec.log" "FEX arm64ec build failed, see build/logs/fex-arm64ec.log" \
    cmake_fex_dll arm64ec arm64ec-w64-mingw32
  log "Building FEX (wow64, log: build/logs/fex-wow64.log)"
  run_logged "$LOGS_DIR/fex-wow64.log" "FEX wow64 build failed, see build/logs/fex-wow64.log" \
    cmake_fex_dll wow64 aarch64-w64-mingw32
  log "Building FEX UnixLib (arm64, log: build/logs/fex-unix.log)"
  run_logged "$LOGS_DIR/fex-unix.log" "FEX UnixLib build failed, see build/logs/fex-unix.log" cmake_fex_unixlib
  printf '%s\n' "$stamp" >"$FEX_BUILD/.gluon-stamp"
}

# Wine looks for the x86 emulators under the names Windows uses (xtajit64.dll for ARM64EC, xtajit.dll for WoW64).
stage_fex() {
  local win_dir="$DIST/lib/wine/aarch64-windows" unix_dir="$DIST/lib/wine/aarch64-unix" f found=0
  mkdir -p "$win_dir" "$unix_dir"
  cp -f "$FEX_BUILD/build-arm64ec/Bin/libarm64ecfex.dll" "$win_dir/libarm64ecfex.dll"
  cp -f "$FEX_BUILD/build-arm64ec/Bin/libarm64ecfex.dll" "$win_dir/xtajit64.dll"
  cp -f "$FEX_BUILD/build-wow64/Bin/libwow64fex.dll" "$win_dir/libwow64fex.dll"
  cp -f "$FEX_BUILD/build-wow64/Bin/libwow64fex.dll" "$win_dir/xtajit.dll"
  for f in "$FEX_BUILD/build-unix"/*.so "$FEX_BUILD/build-unix"/Bin/*.so "$FEX_BUILD/build-unix"/*.dylib \
    "$FEX_BUILD/build-unix"/Bin/*.dylib; do
    [[ -f "$f" ]] || continue
    cp -f "$f" "$unix_dir/"
    found=1
  done
  [[ "$found" == 1 ]] || die "no UnixLib outputs found in $FEX_BUILD/build-unix"
  log "FEX staged in $win_dir and $unix_dir"
}

main() {
  local stamp
  case "${1:-}" in
    "") ;;
    -h | --help) usage; exit 0 ;;
    *) unknown_argument "$1" ;;
  esac
  mkdir -p "$DL" "$LOGS_DIR" "$DIST"
  ensure_llvm_mingw
  ensure_fex_darwin
  stamp="$(fex_stamp)"
  prepare_fex_source "$stamp"
  build_fex "$stamp"
  stage_fex
}

main "$@"
