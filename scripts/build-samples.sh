#!/bin/bash
# Compiles the test samples (offscreen D3D, a DXMT window, text metrics, media decoding, MSHTML, x87 registers) with
# mingw-w64 into tests/samples/bin/.
#
# Usage: scripts/build-samples.sh
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly OUT="$ROOT/tests/samples/bin"
# One row per program or DLL: <source>:<bits>:<libraries>:<options>[:<output name>]
#   source           tests/samples/<source>_test.c (tests/samples/<source>.c for a DLL)
#   bits             64 builds <output>_test.exe, 32 builds <output>_test32.exe (a DLL: <output>.dll either way)
#   libraries        comma-separated import libraries
#   options          "+"-separated: windows (a GUI program, like a game; the default is a console program), dll (a DLL
#                    the programs load), nonx (linked without NX_COMPAT, like many 32-bit games: Wine then maps every
#                    page of the process executable), nx (with NX_COMPAT), -D<name> (a macro of the source)
#   output name      defaults to the source name
readonly SAMPLES=(
  "d3d9:64:d3d9:" "d3d10:64:d3d10,dxgi:" "d3d10:32:d3d10,dxgi:" "d3dcompiler:64:d3d10:" "d3dcompiler:32:d3d10:"
  "d3d11:64:d3d11,dxgi:" "dxmt_surface:64:d3d11,dxgi,dxguid,user32:"
  "dxmt_cross_process:64:d3d11,dxgi,dxguid,user32:" "d3d12:64:d3d12,dxgi,dxguid:"
  "steam_missing_iface:64::" "steam_missing_iface:32::"
  "text_metrics:64:gdi32,user32:" "fullscreen_crash:64:gdi32,user32:windows" "media:64:mfplat,mfreadwrite,mfuuid,ole32:"
  "debug_overflow:64::" "debugger_env:64::" "debug_registers:64::" "mshtml:64:ole32,oleaut32,user32:"
  "mshtml:32:ole32,oleaut32,user32:" "steam_launcher_chain:64:advapi32:" "x87_callee_saved:64::"
  "x87_callee_saved:32::" "module_path:64::" "paint_timer:64:user32:" "socket_short_write:64:ws2_32:"
  # The placed memory samples (see d3d11_placed_memory_test.c): the second one loads a DLL without NX_COMPAT late.
  "d3d11_placed_memory:32:d3d11,dxgi:nonx"
  "d3d11_placed_memory:32:d3d11,dxgi:nx+-DLATE_LOAD:d3d11_placed_memory_late" "nx_incompatible_module:32::dll+nonx"
  # The address space of small placed buffers (see d3d11_small_placed_memory_test.c).
  "d3d11_small_placed_memory:32:d3d11,dxgi:nonx"
  # The bookkeeping of placed memory (see d3d11_placed_memory_stress_test.c) and its fallback in a fragmented address
  # space (see d3d11_placed_memory_fragmented_test.c).
  "d3d11_placed_memory_stress:32:d3d11,dxgi:nonx" "d3d11_placed_memory_fragmented:32:d3d11,dxgi:nonx"
  # The argument buffer ring sample (see d3d11_argument_buffer_test.c).
  "d3d11_argument_buffer:32:d3d11,dxgi:nonx"
  # The draw calls without a vertex shader sample (see d3d11_no_vertex_shader_test.c), in both bitnesses.
  "d3d11_no_vertex_shader:64:d3d11,dxgi:" "d3d11_no_vertex_shader:32:d3d11,dxgi:"
  # The CPU ID registers in the registry (see id_registers_test.c) and a condition variable herd (see
  # condvar_wake_test.c), both about how the arm64 runtime's FEX sees the host.
  "id_registers:64:advapi32:" "condvar_wake:32::"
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
  local input="$ROOT/tests/samples/${source}_test.c" target
  local gcc_args=() lib_names=() option_names=()
  if [[ "$bits" == 32 ]]; then
    triplet=i686-w64-mingw32
    suffix=32
  else
    triplet=x86_64-w64-mingw32
  fi
  IFS=, read -r -a lib_names <<<"$libs"
  for lib in ${lib_names[@]+"${lib_names[@]}"}; do
    gcc_args+=("-l$lib")
  done
  target="${output}_test$suffix.exe"
  IFS=+ read -r -a option_names <<<"$options"
  for option in ${option_names[@]+"${option_names[@]}"}; do
    case "$option" in
      windows) gcc_args+=(-mwindows) ;;
      dll)
        gcc_args+=(-shared)
        input="$ROOT/tests/samples/$source.c"
        target="$output.dll"
        ;;
      nonx) gcc_args+=("-Wl,--disable-nxcompat") ;;
      nx) gcc_args+=("-Wl,--nxcompat") ;;
      -D*) gcc_args+=("$option") ;;
      *) die "$source: unknown sample option $option" ;;
    esac
  done
  log "$target"
  "$triplet-gcc" -O1 -Wall -o "$OUT/$target" "$input" ${gcc_args[@]+"${gcc_args[@]}"} -luuid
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
  for sample in "${STANDINS[@]}"; do
    IFS=: read -r triplet file folder base <<<"$sample"
    build_standin "$triplet" "$file" "$folder" "$base"
  done
}

main "$@"
