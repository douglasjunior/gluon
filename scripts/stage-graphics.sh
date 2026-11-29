#!/bin/bash
# Stages the graphics backends (DXMT, DXVK, vkd3d-proton) from pinned releases into dist/gluon/lib/.
# Releases are downloaded into build/dl/ and verified against the SHA256 values pinned below
# (the same values are recorded in deps.lock).
# KosmicKrisp is staged only if lib/vulkan/ is already populated; see docs/STATUS.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DL="$ROOT/build/dl"
LIB="${DIST:-$ROOT/dist/gluon}/lib"
mkdir -p "$DL" "$LIB"

DXMT_URL=https://github.com/3Shain/dxmt/releases/download/v0.80/dxmt-v0.80-builtin.tar.gz
DXMT_SHA=8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d
DXVK_URL=https://github.com/doitsujin/dxvk/releases/download/v3.2/dxvk-3.2.tar.gz
DXVK_SHA=17449ed21602377971289eb2984750699825ac1bac3bbfa2426b2bba0f355692
VKD3D_URL=https://github.com/HansKristian-Work/vkd3d-proton/releases/download/v3.1/vkd3d-proton-3.1.tar.zst
VKD3D_SHA=b85ea8219b71093a3924913dd7aae6172333dc0c069983ed510816d67f02120b

fetch() { # url sha
  local f="$DL/$(basename "$1")"
  [ -f "$f" ] || curl -fsSL -o "$f" "$1"
  [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" = "$2" ] || { echo "ERROR: checksum mismatch for $f" >&2; exit 1; }
  echo "$f"
}

echo "==> DXMT v0.80"
f="$(fetch "$DXMT_URL" "$DXMT_SHA")"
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

echo "==> DXVK v3.2"
f="$(fetch "$DXVK_URL" "$DXVK_SHA")"
rm -rf "$LIB/dxvk"; mkdir -p "$LIB/dxvk"
tar xzf "$f" -C "$LIB/dxvk" --strip-components=1

echo "==> vkd3d-proton v3.1"
f="$(fetch "$VKD3D_URL" "$VKD3D_SHA")"
rm -rf "$LIB/vkd3d-proton"; mkdir -p "$LIB/vkd3d-proton"
tar --zstd -xf "$f" -C "$LIB/vkd3d-proton" --strip-components=1

if [ -f "$LIB/vulkan/kosmickrisp_icd.json" ]; then
  echo "==> KosmicKrisp present"
else
  echo "==> KosmicKrisp not staged (see docs/STATUS.md)"
fi
