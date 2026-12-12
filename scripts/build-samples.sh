#!/bin/bash
# Compiles the test samples (offscreen D3D, text metrics, media decoding, MSHTML) with mingw-w64 into tests/samples/bin/.
#
# Usage: scripts/build-samples.sh
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly OUT="$ROOT/tests/samples/bin"
# <sample name>:<comma-separated import libraries>[:windows]  (":windows" links a GUI program, like a game; the default is
# a console program)
readonly SAMPLES=(
  "d3d9:d3d9" "d3d10:d3d10,dxgi" "d3d11:d3d11,dxgi" "d3d12:d3d12,dxgi,dxguid" "steam_missing_iface:"
  "text_metrics:gdi32,user32" "fullscreen_crash:gdi32,user32:windows" "media:mfplat,mfreadwrite,mfuuid,ole32" "debug_overflow:" "mshtml:ole32,oleaut32,user32"
)
# Samples also built as 32-bit executables (<name>_test32.exe), for the i386 side of the runtime. Same format.
readonly SAMPLES_I386=("d3d10:d3d10,dxgi" "mshtml:ole32,oleaut32,user32")

# build_sample <name> <libs> <mingw triplet> <output suffix> [windows]
build_sample() {
  local name="$1" libs="$2" triplet="$3" suffix="$4" subsystem="${5:-}" lib
  local link_flags=() lib_names=()
  [[ "$subsystem" != windows ]] || link_flags+=(-mwindows)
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
  local sample name libs subsystem
  mkdir -p "$OUT"
  for sample in "${SAMPLES[@]}"; do
    IFS=: read -r name libs subsystem <<<"$sample"
    build_sample "$name" "$libs" x86_64-w64-mingw32 "" "$subsystem"
  done
  for sample in "${SAMPLES_I386[@]}"; do
    IFS=: read -r name libs subsystem <<<"$sample"
    build_sample "$name" "$libs" i686-w64-mingw32 32 "$subsystem"
  done
}

main "$@"
