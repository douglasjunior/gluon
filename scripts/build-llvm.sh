#!/bin/bash
# Builds the LLVM 15 libraries for the variant's Mac architecture ($MAC_ARCH) that DXMT's shader converter (airconv)
# links into winemetal.so, from the pinned llvm-project source archive, into build/llvm-$MAC_ARCH. DXMT needs exactly
# major version 15 and Homebrew has no such x86_64 package; no LLVM tool is built, only the static libraries and
# headers. The build is cached by a stamp of its inputs (lib/build-prefix.sh), which `--stamp` prints so that CI can key
# its cache on the same inputs.
#
# Usage: scripts/build-llvm.sh [--stamp | --help]     (environment: VARIANT=cx|arm64, default cx)
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
LOG_TO_STDERR=1
# shellcheck source=lib/build-prefix.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/build-prefix.sh"

readonly PFX="$ROOT/build/llvm-$MAC_ARCH"
readonly SRC_DIR="$ROOT/build/llvm-src-$MAC_ARCH"
readonly LIBS=(llvm-project)

usage() {
  comment_block <<'EOF'
Builds the LLVM 15 static libraries and headers for the selected variant's Mac architecture ($MAC_ARCH) that DXMT's
shader converter (airconv) links, from the pinned source archive (sbom.cdx.json: llvm-project), into
build/llvm-<arch>. Prints the prefix on stdout.

Usage: scripts/build-llvm.sh [--stamp | --help]     (environment: VARIANT=cx|arm64, default cx)
  --stamp   print the stamp of the inputs (archive, this script, deployment target) and exit
EOF
}

# CMake does its own toolchain selection; the deployment target is in cmake_args.
configure_build_environment() { :; }

# DXMT's own configuration (docs/DEVELOPMENT.md of the pinned source) plus the macOS deployment target of every other
# Gluon binary. It is part of this script, so a changed flag changes the stamp and rebuilds from a fresh tree.
build_llvm_project() {
  cmake -S llvm -B build -G Ninja \
    "-DCMAKE_INSTALL_PREFIX=$PFX" \
    "-DCMAKE_BUILD_TYPE=Release" \
    "-DCMAKE_OSX_ARCHITECTURES=$MAC_ARCH" \
    "-DCMAKE_OSX_DEPLOYMENT_TARGET=$(min_macos)" \
    "-DLLVM_HOST_TRIPLE=$(darwin_host_triple)" \
    "-DLLVM_TARGETS_TO_BUILD=" \
    "-DLLVM_ENABLE_ASSERTIONS=On" \
    "-DLLVM_ENABLE_ZSTD=Off" \
    "-DLLVM_ENABLE_LIBXML2=Off" \
    "-DLLVM_BUILD_TOOLS=Off" \
    "-DLLVM_INCLUDE_TOOLS=Off" \
    "-DLLVM_INCLUDE_TESTS=Off" \
    "-DLLVM_INCLUDE_EXAMPLES=Off" \
    "-DLLVM_INCLUDE_BENCHMARKS=Off" \
    "-DLLVM_INCLUDE_DOCS=Off" \
    "-DLLVM_VERSION_PRINTER_SHOW_HOST_TARGET_INFO=Off"
  cmake --build build -j"$JOBS"
  cmake --install build
}

main() {
  local want
  case "${1:-}" in
    "") ;;
    --stamp)
      { prefix_inputs_stamp "${BASH_SOURCE[0]}" "${LIBS[@]}"; printf '%s\n' "$MAC_ARCH"; } |
        shasum -a 256 | cut -d' ' -f1
      exit 0
      ;;
    --help | -h) usage; exit 0 ;;
    *) unknown_argument "$1" ;;
  esac
  require_tool cmake "cmake is required (the CI runtime job installs it)"
  require_tool ninja "ninja is required (installed with meson)"
  want="$({ prefix_inputs_stamp "${BASH_SOURCE[0]}" "${LIBS[@]}"; printf '%s\n' "$MAC_ARCH"; } |
    shasum -a 256 | cut -d' ' -f1)"
  build_prefix_if_stale "$want" "LLVM ($MAC_ARCH)"
  printf '%s\n' "$PFX"
}

main "$@"
