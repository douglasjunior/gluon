#!/bin/bash
# Compiles the test samples (offscreen D3D, text metrics, media decoding) with mingw-w64 into tests/samples/bin/.
#
# Usage: scripts/build-samples.sh
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly OUT="$ROOT/tests/samples/bin"
# <sample name>:<comma-separated import libraries>[:windows]  (":windows" links a GUI program, like a game; the default is
# a console program)
readonly SAMPLES=(
  "d3d9:d3d9" "d3d10:d3d10,dxgi" "d3d11:d3d11,dxgi" "d3d12:d3d12,dxgi,dxguid" "text_metrics:gdi32,user32"
  "fullscreen_crash:gdi32,user32:windows" "media:mfplat,mfreadwrite,mfuuid,ole32" "debug_overflow:"
)
# Samples also built as 32-bit executables (<name>_test32.exe), for the i386 side of the runtime. Same format.
readonly SAMPLES_I386=("d3d10:d3d10,dxgi")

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

# The Steam client check runs as 64-bit and 32-bit: the sample loads a stand-in for Valve's steamclient DLL
# (steamclient64.dll or steamclient.dll), which scripts/smoke.sh puts in the prefix's Steam folder.
build_steam_samples() {
  local bits compiler dll
  for bits in 64 32; do
    if [[ "$bits" == 64 ]]; then
      compiler=x86_64-w64-mingw32-gcc dll=steamclient64.dll
    else
      compiler=i686-w64-mingw32-gcc dll=steamclient.dll
    fi
    log "steam_missing_iface ($bits-bit)"
    mkdir -p "$OUT/standin$bits"
    "$compiler" -O1 -Wall -o "$OUT/steam_missing_iface${bits}_test.exe" "$ROOT/tests/samples/steam_missing_iface_test.c"
    "$compiler" -O0 -Wall -shared -o "$OUT/standin$bits/$dll" "$ROOT/tests/samples/steamclient_standin.c"
  done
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
  build_steam_samples
}

main "$@"
