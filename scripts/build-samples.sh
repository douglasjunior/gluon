#!/bin/bash
# Compiles the test samples with mingw-w64 into tests/samples/bin/: <name>_test.exe (64-bit) and, for the samples
# that also run as 32-bit programs, <name>_test32.exe.
#
# Usage: scripts/build-samples.sh
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly OUT="$ROOT/tests/samples/bin"
# <sample name>:<comma-separated import libraries>:<architectures: 64 or 64,32>
readonly SAMPLES=("d3d9:d3d9:64" "d3d11:d3d11,dxgi:64" "d3d12:d3d12,dxgi,dxguid:64" "steam_missing_iface::64"
  "mshtml:ole32,oleaut32,user32:64,32")

# build_sample <name> <libs> <bits>: the 32-bit program gets the "32" suffix.
build_sample() {
  local name="$1" libs="$2" bits="$3" lib cc="x86_64-w64-mingw32-gcc" suffix=""
  if [[ "$bits" == 32 ]]; then
    cc="i686-w64-mingw32-gcc"
    suffix=32
  fi
  local link_flags=() lib_names=()
  if [[ -n "$libs" ]]; then
    IFS=, read -r -a lib_names <<<"$libs"
    for lib in "${lib_names[@]}"; do
      link_flags+=("-l$lib")
    done
  fi
  log "$name ($bits-bit)"
  "$cc" -O1 -Wall -o "$OUT/${name}_test$suffix.exe" "$ROOT/tests/samples/${name}_test.c" ${link_flags[@]+"${link_flags[@]}"} -luuid
}

main() {
  local sample name libs archs bits
  mkdir -p "$OUT"
  for sample in "${SAMPLES[@]}"; do
    IFS=: read -r name libs archs <<<"$sample"
    for bits in ${archs//,/ }; do
      build_sample "$name" "$libs" "$bits"
    done
  done
}

main "$@"
