#!/usr/bin/env bash
# Builds FEX-darwin (libarm64ecfex.dll/xtajit64.dll, libwow64fex.dll/xtajit.dll, and the native arm64 Unix helpers)
# from the pinned FEX-2611 + Darwin patch queue, and stages them into <dist>/lib/wine/aarch64-{windows,unix}/.
#
# Usage: scripts/build-fex.sh        (environment: DIST selects the runtime tree, default dist/gluon-arm64)
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# shellcheck disable=SC2034 # read by die() in lib/common.sh
DIE_PREFIX="build-fex.sh"
readonly BUILD="$ROOT/build"
readonly DL="$BUILD/dl"
readonly LOGS="$LOGS_DIR"
readonly DEPS="$ROOT/scripts/deps.sh"
readonly DIST="${DIST:-$ROOT/dist/gluon-arm64}"
readonly LLVM_MINGW="$BUILD/llvm-mingw"
readonly FEX_DARWIN_REPO="$BUILD/fex-darwin-repo"
readonly FEX_PATCHES="$ROOT/patches/fex"
readonly FEX_SRC="$BUILD/fex-src"
readonly FEX_BUILD="$BUILD/fex-build"
JOBS="$(cpu_count)"
export JOBS
readonly JOBS

ensure_llvm_mingw() {
  if [[ -x "$LLVM_MINGW/bin/arm64ec-w64-mingw32-clang" && -x "$LLVM_MINGW/bin/aarch64-w64-mingw32-clang" ]]; then
    return 0
  fi
  local archive
  archive="$("$DEPS" fetch llvm-mingw "$DL/$("$DEPS" get llvm-mingw file)")"
  log "Extracting llvm-mingw into build/llvm-mingw"
  rm -rf "$LLVM_MINGW"
  mkdir -p "$LLVM_MINGW"
  tar -xJf "$archive" --strip-components=1 -C "$LLVM_MINGW"
}

ensure_fex_darwin() {
  local rev sha archive part
  rev="$("$DEPS" get fex-darwin version)"
  sha="$("$DEPS" get fex-darwin sha256)"
  if stamp_matches "$FEX_DARWIN_REPO" "$sha"; then
    return 0
  fi
  if [[ -d "$FEX_DARWIN_REPO/.git" ]] &&
     [[ "$(git -C "$FEX_DARWIN_REPO" rev-parse HEAD 2>/dev/null || true)" == "$rev" ]]; then
    return 0
  fi
  archive="$("$DEPS" fetch fex-darwin "$DL/fex-darwin-$rev.tar.gz")"
  part="$FEX_DARWIN_REPO.part"
  log "Extracting FEX-darwin $rev into build/fex-darwin-repo"
  rm -rf "$part"
  mkdir -p "$part"
  tar -xzf "$archive" --strip-components=1 -C "$part"
  [[ -f "$part/Darwin/provenance.json" ]] || { rm -rf "$part"; die "$archive has no Darwin/provenance.json"; }
  printf '%s\n' "$sha" >"$part/.gluon-stamp"
  rm -rf "$FEX_DARWIN_REPO"
  mv "$part" "$FEX_DARWIN_REPO"
}

prepare_fex_source() {
  local stamp="$1"
  [[ -d "$FEX_DARWIN_REPO/Darwin" ]] || die "$FEX_DARWIN_REPO is missing"
  if stamp_matches "$FEX_SRC" "$stamp"; then
    return 0
  fi
  log "Preparing FEX-darwin source in build/fex-src (log: build/logs/fex-prepare.log)"
  rm -rf "$FEX_SRC" "$FEX_BUILD"
  python3 - "$FEX_DARWIN_REPO" "$FEX_SRC" "$FEX_PATCHES" >"$LOGS/fex-prepare.log" 2>&1 <<'PY' || die "FEX source preparation failed, see build/logs/fex-prepare.log"
import hashlib
import json
import subprocess
import sys
from pathlib import Path

repo_dir = Path(sys.argv[1])
src_dir = Path(sys.argv[2])
extra_dir = Path(sys.argv[3])
prov = json.loads((repo_dir / "Darwin" / "provenance.json").read_text())
upstream = prov["upstream"]

def run(cmd, cwd=None):
    subprocess.run(cmd, cwd=cwd, check=True)

run(["git", "init", str(src_dir)])
run(["git", "-C", str(src_dir), "remote", "add", "origin", upstream["repository"]])
run(["git", "-C", str(src_dir), "fetch", "--depth", "100", "origin", f"refs/tags/{upstream['tag']}:refs/tags/{upstream['tag']}"])
run(["git", "-C", str(src_dir), "fetch", "--depth", "100", "origin", upstream["commit"]])
run(["git", "-C", str(src_dir), "checkout", "--detach", upstream["commit"]])

patch_root = repo_dir / prov["patchDirectory"]
for entry in prov["patches"]:
    p = patch_root / entry["path"]
    got = hashlib.sha256(p.read_bytes()).hexdigest()
    if got != entry["sha256"]:
        raise RuntimeError(f"SHA-256 mismatch for {p}: {got} != {entry['sha256']}")
    run(["git", "-C", str(src_dir), "apply", "--whitespace=nowarn", str(p)])

if extra_dir.is_dir():
    for p in sorted(extra_dir.glob("*.patch")):
        run(["git", "-C", str(src_dir), "apply", "--whitespace=nowarn", str(p)])

run([
    "git", "-C", str(src_dir), "submodule", "update", "--init", "--depth", "1",
    "External/fmt", "External/range-v3", "External/rpmalloc",
    "External/unordered_dense", "External/xxhash", "Source/Common/cpp-optparse",
])
PY
  printf '%s\n' "$stamp" >"$FEX_SRC/.gluon-stamp"
}

fex_stamp() {
  local repo_rev llvm_ver page_size patches_sha=""
  local -a patches
  repo_rev="$("$DEPS" get fex-darwin version)"
  llvm_ver="$("$DEPS" get llvm-mingw version)"
  page_size="$(getconf PAGESIZE)"
  patches=("$FEX_PATCHES"/*.patch)
  if [[ -f "${patches[0]}" ]]; then
    patches_sha="$(cd "$FEX_PATCHES" && LC_ALL=C shasum -a 256 ./*.patch | shasum -a 256 | cut -d' ' -f1)"
  fi
  printf '%s+%s+pg%s+macos%s+%s\n' "$repo_rev" "$llvm_ver" "$page_size" "$(min_macos)" "$patches_sha"
}

build_fex_targets() {
  local stamp="$1" page_size min target triple
  if stamp_matches "$FEX_BUILD" "$stamp"; then
    return 0
  fi
  page_size="$(getconf PAGESIZE)"
  min="$(min_macos)"
  export PATH="$LLVM_MINGW/bin:$PATH"

  for target in arm64ec wow64; do
    triple=arm64ec-w64-mingw32
    if [[ "$target" == wow64 ]]; then
      triple=aarch64-w64-mingw32
    fi
    log "Building FEX ($target, log: build/logs/fex-$target.log)"
    run_logged "$LOGS/fex-$target.log" "FEX $target build failed, see build/logs/fex-$target.log" \
      bash -c '
        set -euo pipefail
        cmake -S "$1" -B "$2" -G Ninja \
          -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
          -DCMAKE_TOOLCHAIN_FILE="$1/Data/CMake/toolchain_mingw.cmake" \
          -DMINGW_TRIPLE="$3" -DENABLE_LTO=OFF -DENABLE_ASSERTIONS=OFF \
          -DENABLE_JEMALLOC_GLIBC_ALLOC=OFF -DBUILD_TESTING=OFF \
          -DTUNE_ARCH=generic -DTUNE_CPU=none -DRANGES_NATIVE=OFF \
          -DCMAKE_SHARED_LINKER_FLAGS="-Wl,--section-alignment,$4" \
          -DPython_EXECUTABLE="$(command -v python3)" \
          -DCMAKE_CXX_COMPILER_CLANG_SCAN_DEPS="$5/bin/clang-scan-deps"
        cmake --build "$2" --target "${6}fex" --parallel "$JOBS"
      ' _ "$FEX_SRC" "$FEX_BUILD/build-$target" "$triple" "$page_size" "$LLVM_MINGW" "$target"
  done

  log "Building FEX UnixLib (arm64, log: build/logs/fex-unix.log)"
  run_logged "$LOGS/fex-unix.log" "FEX UnixLib build failed, see build/logs/fex-unix.log" \
    bash -c '
      set -euo pipefail
      cmake -S "$1/Source/Windows/UnixLib" -B "$2" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
        -DCMAKE_OSX_ARCHITECTURES=arm64 "-DCMAKE_OSX_DEPLOYMENT_TARGET=$3"
      cmake --build "$2" --parallel "$JOBS"
    ' _ "$FEX_SRC" "$FEX_BUILD/build-unix" "$min"

  printf '%s\n' "$stamp" >"$FEX_BUILD/.gluon-stamp"
}

stage_fex() {
  local win_dir="$DIST/lib/wine/aarch64-windows"
  local unix_dir="$DIST/lib/wine/aarch64-unix"
  local f found=0
  mkdir -p "$win_dir" "$unix_dir"

  cp -f "$FEX_BUILD/build-arm64ec/Bin/libarm64ecfex.dll" "$win_dir/libarm64ecfex.dll"
  cp -f "$FEX_BUILD/build-arm64ec/Bin/libarm64ecfex.dll" "$win_dir/xtajit64.dll"
  cp -f "$FEX_BUILD/build-wow64/Bin/libwow64fex.dll" "$win_dir/libwow64fex.dll"
  cp -f "$FEX_BUILD/build-wow64/Bin/libwow64fex.dll" "$win_dir/xtajit.dll"

  for f in "$FEX_BUILD/build-unix"/*.so "$FEX_BUILD/build-unix"/Bin/*.so "$FEX_BUILD/build-unix"/*.dylib "$FEX_BUILD/build-unix"/Bin/*.dylib; do
    [[ -f "$f" ]] || continue
    cp -f "$f" "$unix_dir/"
    found=1
  done
  [[ "$found" == 1 ]] || die "no UnixLib outputs found in $FEX_BUILD/build-unix"
  log "FEX staged in $win_dir and $unix_dir"
}

main() {
  local stamp
  mkdir -p "$DL" "$LOGS" "$DIST"
  ensure_llvm_mingw
  ensure_fex_darwin
  stamp="$(fex_stamp)"
  prepare_fex_source "$stamp"
  build_fex_targets "$stamp"
  stage_fex
}

main "$@"
