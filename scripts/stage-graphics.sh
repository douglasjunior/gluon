#!/bin/bash
# Stages the graphics backends (DXMT, DXVK, vkd3d-proton) into the variant's runtime, dist/runtimes/<variant>/lib/.
# DXMT is built from the pinned source (scripts/build-dxmt.sh); DXVK and vkd3d-proton come from pinned releases
# downloaded into build/dl/ and verified against the SHA-256 pins in sbom.cdx.json (via scripts/deps.sh).
# KosmicKrisp is staged only if lib/vulkan/ is already populated; see docs/STATUS.md.
#
# Usage: scripts/stage-graphics.sh        (environment: VARIANT selects the runtime variant, default cx)
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly DL="$ROOT/build/dl"
readonly LIB="$DIST/lib"
readonly DEPS="$ROOT/scripts/deps.sh"

# fetch_component <component>: prints the downloaded, sha256-verified file (pins live in sbom.cdx.json).
fetch_component() {
  "$DEPS" fetch "$1" "$DL/$("$DEPS" get "$1" file)"
}

# Wine's own d3d11/d3d10core/dxgi/d3d12/d3d12core move to lib/wined3d/: the loader searches the dll dir before
# WINEDLLPATH, so they must not live next to the other builtins (DXMT/D3DMetal/vkd3d override them). Only the DLLs a
# backend replaces move. d3d10.dll, the D3D10 API and effects layer on top of d3d10core that d3d10_1.dll forwards to,
# is the same for every backend and none ships one, so it stays where every routing finds it.
move_wined3d_dlls() {
  local arch dll
  for arch in x86_64-windows aarch64-windows i386-windows; do
    [[ -d "$LIB/wine/$arch" ]] || continue
    mkdir -p "$LIB/wined3d/$arch"
    for dll in d3d11.dll d3d10core.dll dxgi.dll d3d12.dll d3d12core.dll; do
      if [[ -f "$LIB/wine/$arch/$dll" ]]; then
        mv -f "$LIB/wine/$arch/$dll" "$LIB/wined3d/$arch/$dll"
      fi
    done
  done
}

stage_dxmt() {
  local built moved=0
  log "DXMT $("$DEPS" get dxmt tag) with patches/dxmt"
  built="$("$ROOT/scripts/build-dxmt.sh")"
  rm -rf "$LIB/dxmt"
  mkdir -p "$LIB/dxmt"
  # The stamp is the build cache's, not part of the runtime.
  tar -C "$built" --exclude=.gluon-stamp -cf - . | tar -C "$LIB/dxmt" -xf -
  if [[ -d "$LIB/wine/x86_64-unix" ]]; then
    cp -f "$LIB/dxmt/x86_64-unix/winemetal.so" "$LIB/wine/x86_64-unix/winemetal.so"
    moved=1
  fi
  if [[ -d "$LIB/wine/aarch64-unix" ]]; then
    cp -f "$LIB/dxmt/aarch64-unix/winemetal.so" "$LIB/wine/aarch64-unix/winemetal.so"
    moved=1
  fi
  [[ "$moved" == 0 ]] || move_wined3d_dlls
}

stage_dxvk() {
  local archive
  log "DXVK $("$DEPS" get dxvk version)"
  archive="$(fetch_component dxvk)"
  rm -rf "$LIB/dxvk"
  mkdir -p "$LIB/dxvk"
  tar xzf "$archive" -C "$LIB/dxvk" --strip-components=1
}

stage_vkd3d_proton() {
  local archive
  log "vkd3d-proton $("$DEPS" get vkd3d-proton version)"
  archive="$(fetch_component vkd3d-proton)"
  rm -rf "$LIB/vkd3d-proton"
  mkdir -p "$LIB/vkd3d-proton"
  tar --zstd -xf "$archive" -C "$LIB/vkd3d-proton" --strip-components=1
}

report_kosmickrisp() {
  if [[ -f "$LIB/vulkan/kosmickrisp_icd.json" ]]; then
    log "KosmicKrisp present"
  else
    log "KosmicKrisp not staged (see docs/STATUS.md)"
  fi
}

main() {
  mkdir -p "$DL" "$LIB"
  stage_dxmt
  stage_dxvk
  stage_vkd3d_proton
  report_kosmickrisp
}

main "$@"
