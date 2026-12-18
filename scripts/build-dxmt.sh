#!/bin/bash
# Builds DXMT (Direct3D 10/11 to Metal) from the pinned source with patches/dxmt.
#
# Usage: scripts/build-dxmt.sh [--help]     (environment: VARIANT=cx|arm64, default cx)
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
LOG_TO_STDERR=1
# shellcheck source=lib/build-prefix.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/build-prefix.sh"

readonly SUBMODULE="$ROOT/third_party/dxmt"
readonly PATCH_DIR="$ROOT/patches/dxmt"
# One build tree per runtime variant: the PE import libraries come from that variant's Wine.
readonly WORK="$ROOT/build/dxmt-$VARIANT"
readonly SRC="$WORK/src"
readonly STAGE="$WORK/stage"
readonly MESON_OPTIONS=(--buildtype release --strip)

usage() {
  comment_block <<'EOF'
Builds DXMT from the source pinned as third_party/dxmt with the patches in patches/dxmt, against the installed Wine in
$DIST, and prints the staged tree: x86_64-windows/ (cx) or aarch64-windows/ (arm64), i386-windows/ and
<arch>-unix/winemetal.so. LLVM 15 comes from scripts/build-llvm.sh, which runs only when the DXMT stage is not
current. The build is cached: a stamp records every input, and a stage another worktree built with the same stamp is
copied instead of built (stamp_matches and reuse_from_worktree in lib/common.sh).

Usage: scripts/build-dxmt.sh [--help]     (environment: VARIANT=cx|arm64, default cx)
EOF
}

# pe64_arch: the meson cross-file suffix and compiler prefix for the variant's 64-bit Windows side.
pe64_arch() {
  case "$VARIANT" in
    arm64) echo arm64ec ;;
    *) echo win64 ;;
  esac
}

pe64_cxx() {
  case "$VARIANT" in
    arm64) echo arm64ec-w64-mingw32-g++ ;;
    *) echo x86_64-w64-mingw32-g++ ;;
  esac
}

# stamp <LLVM stamp>: everything the output depends on: the pinned source (the commit fixes its include/native/directx
# submodule), this script (its meson options) and the shared build steps, the patches, the LLVM build, the Wine the PE
# code links against and the versions of the tools that compile it.
stamp() {
  local llvm_stamp="$1" wine_stamp cxx64
  wine_stamp="$(cat "$DIST/.gluon-wine-stamp" 2>/dev/null || true)"
  cxx64="$(pe64_cxx)"
  {
    prefix_inputs_stamp "${BASH_SOURCE[0]}" dxmt
    cat "$PATCH_DIR"/*.patch
    printf '%s\n' "$VARIANT" "$llvm_stamp" "$wine_stamp" "$(meson --version)" "$("$cxx64" -dumpversion)" \
      "$(i686-w64-mingw32-g++ -dumpversion)" "$(xcrun -sdk macosx metal --version | head -n 1)"
  } | shasum -a 256 | cut -d' ' -f1
}

# tag_source: gives the copy a one-commit repository with an annotated tag of the pinned release (`git describe` skips
# lightweight tags). DXMT's meson.build labels the build with `git describe --always` (the version the Metal HUD and the
# log show) and falls back to the project's placeholder version when it finds no repository; a repository found above
# build/ would describe Gluon.
tag_source() {
  local tag
  tag="$("$DEPS" get dxmt tag)"
  # The user's git configuration (signing, hooks, templates) must not change what these commands do.
  local -a git=(git -C "$SRC" -c user.name=gluon -c user.email=gluon@localhost -c commit.gpgSign=false
    -c tag.gpgSign=false -c tag.forceSignAnnotated=false -c core.hooksPath=/dev/null -c init.templateDir=)
  "${git[@]}" init -q
  "${git[@]}" commit -q --allow-empty -m "DXMT $tag"
  "${git[@]}" tag -a -m "DXMT $tag" "$tag"
}

# Copies the pinned tree (without git metadata) and applies the patches in order; a patch that no longer fits fails.
prepare_source() {
  local pin head p
  pin="$("$DEPS" get dxmt version)"
  head="$(git -C "$SUBMODULE" rev-parse HEAD 2>/dev/null)" ||
    die "third_party/dxmt is missing (run: git submodule update --init --recursive third_party/dxmt)"
  [[ "$head" == "$pin" ]] || die "third_party/dxmt is at $head, the SBOM pins $pin (run: git submodule update)"
  [[ -f "$SUBMODULE/include/native/directx/d3d11.h" ]] ||
    die "DXMT's include/native/directx submodule is missing (run: git submodule update --init --recursive third_party/dxmt)"
  rm -rf "$SRC"
  mkdir -p "$SRC"
  rsync -a --exclude=.git --exclude=.gitmodules "$SUBMODULE/" "$SRC/"
  tag_source
  for p in "$PATCH_DIR"/*.patch; do
    patch -p1 --fuzz=0 -d "$SRC" -s <"$p" || die "patch failed: $p"
  done
}

# meson_build <win64|arm64ec|win32> <LLVM prefix>: configures, compiles and installs one architecture into the stage.
meson_build() {
  local arch="$1" llvm="$2" dir="$WORK/$1"
  # DXMT's native tools run as the variant's Mac architecture, like Wine.
  local -x MACOSX_DEPLOYMENT_TARGET
  MACOSX_DEPLOYMENT_TARGET="$(min_macos)"
  meson setup "$dir" "$SRC" --cross-file "$SRC/build-$arch.txt" "${MESON_OPTIONS[@]}" --prefix "$STAGE" \
    -Dnative_llvm_path="$llvm" -Dwine_install_path="$DIST" &&
    meson compile -C "$dir" -j "$JOBS" &&
    meson install -C "$dir"
}

# build_arch <win64|win32> <LLVM prefix>
build_arch() {
  log "DXMT $1 (log: build/logs/dxmt-$1.log)"
  run_logged "$LOGS_DIR/dxmt-$1.log" "DXMT $1 build failed, see build/logs/dxmt-$1.log" meson_build "$1" "$2"
}

build() {
  local llvm="$1" stamp="$2" arch64
  arch64="$(pe64_arch)"
  prepare_source
  rm -rf "${WORK:?}/$arch64" "${WORK:?}/win32" "$STAGE"
  build_arch "$arch64" "$llvm"
  build_arch win32 "$llvm"
  printf '%s\n' "$stamp" >"$STAGE/.gluon-stamp"
}

main() {
  case "${1:-}" in
    "") ;;
    --help | -h) usage; exit 0 ;;
    *) unknown_argument "$1" ;;
  esac
  local tool llvm want cxx64 win64_dir llvm_stamp
  mkdir -p "$LOGS_DIR"
  if [[ "$VARIANT" == arm64 ]]; then
    ensure_llvm_mingw
    export PATH="$LLVM_MINGW/bin:$PATH"
    win64_dir="$DIST/lib/wine/aarch64-windows"
  else
    win64_dir="$DIST/lib/wine/x86_64-windows"
  fi
  cxx64="$(pe64_cxx)"
  for tool in meson ninja rsync patch "$cxx64" i686-w64-mingw32-g++ xxd; do
    require_tool "$tool" "$tool is required to build DXMT"
  done
  xcrun -sdk macosx metal --version >/dev/null 2>&1 ||
    die "Apple's Metal Toolchain is missing (DXMT compiles Metal shaders; install it with: xcodebuild -downloadComponent MetalToolchain)"
  [[ -f "$win64_dir/libwinecrt0.a" ]] || die "$DIST has no installed Wine: build it first (scripts/build.sh --variant=$VARIANT)"
  llvm_stamp="$("$ROOT/scripts/build-llvm.sh" --stamp)"
  want="$(stamp "$llvm_stamp")"
  if ! stamp_matches "$STAGE" "$want" && ! reuse_from_worktree "$want" "$STAGE"; then
    llvm="$("$ROOT/scripts/build-llvm.sh")"
    build "$llvm" "$want"
  fi
  printf '%s\n' "$STAGE"
}

main "$@"
