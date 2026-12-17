#!/bin/bash
# Compiles the test samples (offscreen D3D, text metrics, media decoding, MSHTML, x87 registers) with mingw-w64 into
# tests/samples/bin/.
#
# Usage: scripts/build-samples.sh
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly OUT="$ROOT/tests/samples/bin"
# One row per executable: <source>:<bits>:<libraries>:<options>[:<output name>]
#   source           tests/samples/<source>_test.c
#   bits             64 builds <output>_test.exe, 32 builds <output>_test32.exe
#   libraries        comma-separated import libraries
#   options          "+"-separated: windows (a GUI program, like a game; the default is a console program), nonx (linked
#                    without NX_COMPAT, like many 32-bit games: Wine then maps every page of the process executable),
#                    nx (with NX_COMPAT), -D<name> (a macro of the source)
#   output name      defaults to the source name
readonly SAMPLES=(
  "d3d9:64:d3d9:" "d3d10:64:d3d10,dxgi:" "d3d10:32:d3d10,dxgi:" "d3dcompiler:64:d3d10:" "d3dcompiler:32:d3d10:"
  "d3d11:64:d3d11,dxgi:" "d3d12:64:d3d12,dxgi,dxguid:" "steam_missing_iface:64::" "steam_missing_iface:32::"
  "text_metrics:64:gdi32,user32:" "fullscreen_crash:64:gdi32,user32:windows" "media:64:mfplat,mfreadwrite,mfuuid,ole32:"
  "debug_overflow:64::" "debugger_env:64::" "debug_registers:64::" "mshtml:64:ole32,oleaut32,user32:"
  "mshtml:32:ole32,oleaut32,user32:" "steam_launcher_chain:64:advapi32:" "x87_callee_saved:64::"
  "x87_callee_saved:32::"
  # The placed memory samples (see d3d11_placed_memory_test.c): the second one loads a DLL without NX_COMPAT late.
  "d3d11_placed_memory:32:d3d11,dxgi:nonx"
  "d3d11_placed_memory:32:d3d11,dxgi:nx+-DLATE_LOAD:d3d11_placed_memory_late"
  # The argument buffer ring sample (see d3d11_argument_buffer_test.c).
  "d3d11_argument_buffer:32:d3d11,dxgi:nonx"
  # The draw calls without a vertex shader sample (see d3d11_no_vertex_shader_test.c), in both bitnesses.
  "d3d11_no_vertex_shader:64:d3d11,dxgi:" "d3d11_no_vertex_shader:32:d3d11,dxgi:"
)
# The stand-ins for Valve's steamclient DLL (tests/samples/steamclient_standin.c), which scripts/smoke.sh feeds to the
# launcher as the files setup would fetch: <mingw triplet>:<file name>:<output folder>:<image base>. Each is linked at
# the image base of the Steam client sample of its bitness (the default one of an executable), so that Wine has to
# relocate it and the ImageBase check in that sample means something.
readonly STANDINS=(
  "x86_64-w64-mingw32:steamclient64.dll:standin64:0x140000000" "i686-w64-mingw32:steamclient.dll:standin32:0x400000"
)

# build_sample <source> <bits> <libraries> <options> [<output name>]
build_sample() {
  local source="$1" bits="$2" libs="$3" options="$4" output="${5:-$1}" triplet suffix="" lib option
  local link_flags=() lib_names=() option_names=()
  if [[ "$bits" == 32 ]]; then
    triplet=i686-w64-mingw32
    suffix=32
  else
    triplet=x86_64-w64-mingw32
  fi
  IFS=, read -r -a lib_names <<<"$libs"
  for lib in ${lib_names[@]+"${lib_names[@]}"}; do
    link_flags+=("-l$lib")
  done
  IFS=+ read -r -a option_names <<<"$options"
  for option in ${option_names[@]+"${option_names[@]}"}; do
    case "$option" in
      windows) link_flags+=(-mwindows) ;;
      nonx) link_flags+=("-Wl,--disable-nxcompat") ;;
      nx) link_flags+=("-Wl,--nxcompat") ;;
      -D*) link_flags+=("$option") ;;
      *) die "$source: unknown sample option $option" ;;
    esac
  done
  log "${output}_test$suffix"
  "$triplet-gcc" -O1 -Wall -o "$OUT/${output}_test$suffix.exe" "$ROOT/tests/samples/${source}_test.c" \
    ${link_flags[@]+"${link_flags[@]}"} -luuid
}

# The DLL without NX_COMPAT that d3d11_placed_memory_late_test loads after its buffers exist.
build_nx_incompatible_module() {
  log "nx_incompatible_module"
  i686-w64-mingw32-gcc -O1 -Wall -shared -Wl,--disable-nxcompat -o "$OUT/nx_incompatible_module.dll" \
    "$ROOT/tests/samples/nx_incompatible_module.c"
}

# build_standin <mingw triplet> <file name> <output folder> <image base>
build_standin() {
  local triplet="$1" file="$2" folder="$3" base="$4"
  log "steamclient stand-in $file"
  mkdir -p "$OUT/$folder"
  "$triplet-gcc" -O1 -Wall -shared -Wl,--image-base,"$base" -o "$OUT/$folder/$file" \
    "$ROOT/tests/samples/steamclient_standin.c"
}

main() {
  local sample source bits libs options output triplet file folder base
  mkdir -p "$OUT"
  for sample in "${SAMPLES[@]}"; do
    IFS=: read -r source bits libs options output <<<"$sample"
    build_sample "$source" "$bits" "$libs" "$options" "$output"
  done
  build_nx_incompatible_module
  for sample in "${STANDINS[@]}"; do
    IFS=: read -r triplet file folder base <<<"$sample"
    build_standin "$triplet" "$file" "$folder" "$base"
  done
}

main "$@"
