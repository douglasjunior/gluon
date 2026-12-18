#!/bin/bash
# Builds the LLVM 15 libraries for the variant's Mac architecture ($MAC_ARCH) that DXMT's shader converter (airconv)
# links into winemetal.so, from the pinned llvm-project source archive, into build/llvm-$MAC_ARCH. DXMT needs exactly
# major version 15 and Homebrew has no such x86_64 package; no LLVM tool is built, only the static libraries and
# headers. The build is cached by a stamp of its inputs (lib/build-prefix.sh); `--stamp` and `--prefix` print the stamp
# and the directory, so that CI can cache that directory under the same inputs.
#
# Usage: scripts/build-llvm.sh [--stamp | --prefix | --help]     (environment: VARIANT=cx|arm64, default cx)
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

Usage: scripts/build-llvm.sh [--stamp | --prefix | --help]     (environment: VARIANT=cx|arm64, default cx)
  --stamp   print the stamp of the inputs (archive, this script, deployment target, Mac architecture) and exit
  --prefix  print the directory the libraries are installed into and exit
EOF
}

# CMake does its own toolchain selection; the deployment target is in cmake_args.
configure_build_environment() { :; }

# DXMT's own configuration (docs/DEVELOPMENT.md and .github/workflows/ci.yml of the pinned source) plus the macOS
# deployment target of every other Gluon binary. The assertions stay on because DXMT's release builds link an LLVM built
# with them, so the shader converter runs the LLVM its authors test. It is part of this script, so a changed flag
# changes the stamp and rebuilds from a fresh tree.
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

# stamp: the inputs of the build (prefix_inputs_stamp names the Mac architecture for arm64, and PFX does for both).
stamp() { prefix_inputs_stamp "${BASH_SOURCE[0]}" "${LIBS[@]}"; }

main() {
  case "${1:-}" in
    "") ;;
    --stamp) stamp; exit 0 ;;
    --prefix) printf '%s\n' "$PFX"; exit 0 ;;
    --help | -h) usage; exit 0 ;;
    *) unknown_argument "$1" ;;
  esac
  require_tool cmake "cmake is required (the CI runtime job installs it)"
  require_tool ninja "ninja is required (installed with meson)"
  build_prefix_if_stale "$(stamp)" "LLVM ($MAC_ARCH)"
  printf '%s\n' "$PFX"
}

main "$@"
