#!/bin/bash
# Builds the Steam integration of a runtime variant into its tree (dist/runtimes/<variant>): the overlay shim, GL fix
# and loader, lsteamclient (PE + Unix) and gluon_bridge.exe. Run by build.sh, which selects the variant (VARIANT); the
# enabler belongs to the tool (scripts/build-tool.sh).
#
# Usage: scripts/build-steam.sh
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly OUT="$DIST/lib"
# The Wine directory names of the variant's 64-bit Windows code and of its Unix side.
PE64_DIR="$(gnu_arch "$MAC_ARCH")-windows"
UNIX_DIR="$(gnu_arch "$MAC_ARCH")-unix"
readonly PE64_DIR UNIX_DIR
JOBS="$(cpu_count)"
readonly JOBS

# Overlay shim (universal): lets Valve's overlay hooks see D3DMetal 4 / HDR frames.
# The overlay loader dlopens it via GLUON_OVERLAY_SHIM.
build_overlay_shim() {
  log "overlay shim"
  make -C "$ROOT/components/overlay-shim" all OUT="$OUT" >/dev/null
}

# Overlay GL fix: Valve's overlay streams its vertex data with thousands of tiny glBufferSubData calls per
# frame; on Apple's Metal-backed OpenGL each forces a command-buffer submit (fps decay on GL/wined3d titles).
build_overlay_glfix() {
  log "overlay glfix"
  make -C "$ROOT/components/overlay-glfix" all OUT="$OUT" >/dev/null
}

# Overlay loader (universal): inserted into the game's process by gluon_bridge.exe, loads the overlay and the shim.
build_overlay_loader() {
  log "overlay loader"
  make -C "$ROOT/components/overlay-loader" all OUT="$OUT" >/dev/null
}

# lsteamclient PE DLLs. The tree is copied into the Wine source by scripts/prepare-lsteamclient.sh before configure.
# Always refreshed: `make install` may have put its own copy there.
build_lsteamclient_pe() {
  log "lsteamclient (PE)"
  make -C "$WINE_BUILD" -j"$JOBS" \
    "dlls/lsteamclient/i386-windows/lsteamclient.dll" \
    "dlls/lsteamclient/$PE64_DIR/lsteamclient.dll" >/dev/null
  cp -f "$WINE_BUILD/dlls/lsteamclient/i386-windows/lsteamclient.dll" "$OUT/wine/i386-windows/lsteamclient.dll"
  cp -f "$WINE_BUILD/dlls/lsteamclient/$PE64_DIR/lsteamclient.dll" "$OUT/wine/$PE64_DIR/lsteamclient.dll"
}

# lsteamclient.so (Unix side): components/lsteamclient/Makefile.
build_lsteamclient_unix() {
  log "lsteamclient (unix $MAC_ARCH)"
  make -C "$ROOT/components/lsteamclient" -j"$JOBS" all \
    MAC_ARCH="$MAC_ARCH" WINE_SRC="$WINE_SRC" WINE_BUILD="$WINE_BUILD" OUT="$OUT/wine/$UNIX_DIR" >/dev/null
}

build_lsteamclient() {
  build_lsteamclient_pe
  build_lsteamclient_unix
}

# gluon_bridge.exe (live ActiveProcess PID bridge for Steamworks), built for the variant's 64-bit Windows code.
build_gluon_bridge() {
  log "gluon_bridge"
  if [[ "$VARIANT" == arm64 ]]; then
    make -C "$ROOT/components/steam-shim" all \
      MINGW_CC="$LLVM_MINGW/bin/aarch64-w64-mingw32-clang" OUT="$OUT/wine/$PE64_DIR" >/dev/null
  else
    make -C "$ROOT/components/steam-shim" all OUT="$OUT/wine/$PE64_DIR" >/dev/null
  fi
}

main() {
  use_homebrew_bison_flex
  mkdir -p "$OUT"
  build_overlay_shim
  build_overlay_glfix
  build_overlay_loader
  [[ -d "$WINE_BUILD" ]] || die "$WINE_BUILD is missing: lsteamclient and gluon_bridge need a Wine build (./scripts/build.sh)"
  build_lsteamclient
  build_gluon_bridge
}

main "$@"
