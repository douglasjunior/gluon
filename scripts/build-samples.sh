#!/bin/bash
# Compiles the offscreen D3D test samples with mingw-w64 into tests/samples/bin/.
#
# Usage: scripts/build-samples.sh
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly OUT="$ROOT/tests/samples/bin"
# <sample name>:<comma-separated import libraries>
readonly SAMPLES=("d3d9:d3d9" "d3d10:d3d10,dxgi" "d3d11:d3d11,dxgi" "d3d12:d3d12,dxgi,dxguid" "steam_missing_iface:")
# Samples also built as 32-bit executables (<name>_test32.exe), for the i386 side of the runtime.
readonly SAMPLES_I386=("d3d10:d3d10,dxgi")

# build_sample <name> <libs> <mingw triplet> <output suffix>
build_sample() {
  local name="$1" libs="$2" triplet="$3" suffix="$4" lib
  local link_flags=() lib_names=()
  if [[ -n "$libs" ]]; then
    IFS=, read -r -a lib_names <<<"$libs"
    for lib in "${lib_names[@]}"; do
      link_flags+=("-l$lib")
    done
  fi
  log "$name"
  "$triplet-gcc" -O1 -Wall -o "$OUT/${name}_test$suffix.exe" "$ROOT/tests/samples/${name}_test.c" ${link_flags[@]+"${link_flags[@]}"} -luuid
}

main() {
  local sample
  mkdir -p "$OUT"
  for sample in "${SAMPLES[@]}"; do
    build_sample "${sample%%:*}" "${sample#*:}" x86_64-w64-mingw32 ""
  done
  for sample in "${SAMPLES_I386[@]}"; do
    build_sample "${sample%%:*}" "${sample#*:}" i686-w64-mingw32 32
  done
}

main "$@"
