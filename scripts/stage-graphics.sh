#!/bin/bash
# Stages the graphics backends (DXMT, DXVK, vkd3d-proton) from pinned releases into dist/gluon/lib/.
# Releases are downloaded into build/dl/ and verified against the SHA-256 pins in sbom.cdx.json (via scripts/deps.sh).
# KosmicKrisp is staged only if lib/vulkan/ is already populated; see docs/STATUS.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DL="$ROOT/build/dl"
LIB="${DIST:-$ROOT/dist/gluon}/lib"
mkdir -p "$DL" "$LIB"

DEPS="$ROOT/scripts/deps.sh"
fetch() { # component -> downloaded, sha256-verified file (pins live in sbom.cdx.json)
  "$DEPS" fetch "$1" "$DL/$("$DEPS" get "$1" file)"
}

echo "==> DXMT $("$DEPS" get dxmt version)"
f="$(fetch dxmt)"
rm -rf "$LIB/dxmt"; mkdir -p "$LIB/dxmt"
tar xzf "$f" -C "$LIB/dxmt" --strip-components=1
if [ -d "$LIB/wine/x86_64-unix" ]; then
  cp -f "$LIB/dxmt/x86_64-unix/winemetal.so" "$LIB/wine/x86_64-unix/winemetal.so"
  # Move Wine's own d3d11/d3d10core/dxgi/d3d10/d3d12(core) to lib/wined3d/: the loader searches the
  # dll dir before WINEDLLPATH, so they must not live next to the other builtins (DXMT/D3DMetal/vkd3d override them).
  for arch in x86_64-windows i386-windows; do
    mkdir -p "$LIB/wined3d/$arch"
    for dll in d3d11.dll d3d10core.dll dxgi.dll d3d10.dll d3d12.dll d3d12core.dll; do
      [ -f "$LIB/wine/$arch/$dll" ] && mv -f "$LIB/wine/$arch/$dll" "$LIB/wined3d/$arch/$dll"
    done
  done
fi

echo "==> DXVK $("$DEPS" get dxvk version)"
f="$(fetch dxvk)"
rm -rf "$LIB/dxvk"; mkdir -p "$LIB/dxvk"
tar xzf "$f" -C "$LIB/dxvk" --strip-components=1

echo "==> vkd3d-proton $("$DEPS" get vkd3d-proton version)"
f="$(fetch vkd3d-proton)"
rm -rf "$LIB/vkd3d-proton"; mkdir -p "$LIB/vkd3d-proton"
tar --zstd -xf "$f" -C "$LIB/vkd3d-proton" --strip-components=1

if [ -f "$LIB/vulkan/kosmickrisp_icd.json" ]; then
  echo "==> KosmicKrisp present"
else
  echo "==> KosmicKrisp not staged (see docs/STATUS.md)"
fi
