#!/bin/bash
# Compiles the test samples (offscreen D3D, text metrics, media decoding) with mingw-w64 into tests/samples/bin/.
#
# Usage: scripts/build-samples.sh
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly OUT="$ROOT/tests/samples/bin"
readonly CC=x86_64-w64-mingw32-gcc
# <sample name>:<comma-separated import libraries>[:windows]  (":windows" links a GUI program, like a game; the default is
# a console program)
readonly SAMPLES=(
  "d3d9:d3d9" "d3d11:d3d11,dxgi" "d3d12:d3d12,dxgi,dxguid" "steam_missing_iface:" "text_metrics:gdi32,user32"
  "fullscreen_crash:gdi32,user32:windows" "media:mfplat,mfreadwrite,mfuuid,ole32" "debug_overflow:"
)

build_sample() {
  local name="$1" libs="$2" subsystem="${3:-}" lib
  local link_flags=() lib_names=()
  [[ "$subsystem" != windows ]] || link_flags+=(-mwindows)
  if [[ -n "$libs" ]]; then
    IFS=, read -r -a lib_names <<<"$libs"
    for lib in "${lib_names[@]}"; do
      link_flags+=("-l$lib")
    done
  fi
  log "$name"
  "$CC" -O1 -Wall -o "$OUT/${name}_test.exe" "$ROOT/tests/samples/${name}_test.c" ${link_flags[@]+"${link_flags[@]}"} -luuid
}

main() {
  local sample name libs subsystem
  mkdir -p "$OUT"
  for sample in "${SAMPLES[@]}"; do
    IFS=: read -r name libs subsystem <<<"$sample"
    build_sample "$name" "$libs" "$subsystem"
  done
}

main "$@"
