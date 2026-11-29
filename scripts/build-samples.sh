#!/bin/bash
# Compiles the offscreen D3D test samples with mingw-w64 into tests/samples/bin/.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/tests/samples/bin"
mkdir -p "$OUT"
CC=x86_64-w64-mingw32-gcc
for t in d3d9:d3d9 d3d11:d3d11,dxgi d3d12:d3d12,dxgi,dxguid; do
  name="${t%%:*}"; libs="${t#*:}"
  echo "==> $name"
  "$CC" -O1 -Wall -o "$OUT/${name}_test.exe" "$ROOT/tests/samples/${name}_test.c" \
    $(echo "$libs" | tr ',' '\n' | sed 's/^/-l/' | tr '\n' ' ') -luuid
done
