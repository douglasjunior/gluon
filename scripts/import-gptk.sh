#!/bin/bash
# Imports the user's own Game Porting Toolkit runtime into dist/gluon/lib/gptk/.
# Usage: ./scripts/import-gptk.sh [--dist <dir>] <path-to-GPTK .dmg or extracted folder>
#   --dist <dir>  target dist directory (default dist/gluon). Note: D3DMetal only works on the default
#                 CodeWeavers-based variant; the "Gluon (Wine 11)" dist (dist/gluon-wine11) cannot use it.
#        ./scripts/import-gptk.sh --open   (opens Apple's download page in your browser)
# Nothing is downloaded and nothing from the toolkit is ever committed (lib/gptk/ is gitignored).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist/gluon"
if [ "${1:-}" = "--dist" ]; then
  [ -n "${2:-}" ] || { echo "ERROR: --dist needs a directory" >&2; exit 2; }
  DIST="$(cd "$2" 2>/dev/null && pwd)" || { echo "ERROR: dist directory $2 not found" >&2; exit 1; }
  shift 2
fi
if [ "$(cat "$DIST/share/gluon/variant" 2>/dev/null)" = "upstream" ]; then
  echo "WARNING: $DIST is the upstream Wine 11 variant; D3DMetal is not supported there (see docs/STATUS.md)." >&2
fi
DEST="$DIST/lib/gptk"
SRC="${1:-}"
if [ "$SRC" = "--open" ]; then
  open "https://developer.apple.com/download/all/?q=game"
  echo "Opened Apple's download page. Which file to download:"
  echo "  - Recommended (macOS 27+): Game Porting Toolkit 4.0 (e.g. 4.0 beta 3)"
  echo "  - Stable fallback: Game Porting Toolkit 3.0"
  echo "  - Pick the 'Evaluation environment for Windows games' .dmg (not Metal Shader Converter)."
  echo "Then run:"
  echo "  ./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg"
  exit 0
fi
[ -n "$SRC" ] || { sed -n '2,7p' "$0"; exit 2; }
[ -e "$SRC" ] || { echo "ERROR: $SRC not found" >&2; exit 1; }

m1="" m2=""
cleanup() {
  [ -z "$m2" ] || { hdiutil detach -quiet "$m2" || true; rmdir "$m2" 2>/dev/null || true; }
  [ -z "$m1" ] || { hdiutil detach -quiet "$m1" || true; rmdir "$m1" 2>/dev/null || true; }
}
trap cleanup EXIT

if [ -f "$SRC" ] && [[ "$SRC" == *.dmg ]]; then
  m1="$(mktemp -d /tmp/gluon-gptk1.XXXXXX)"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$m1" "$SRC"
  SRC="$m1"
  inner="$(find "$m1" -maxdepth 2 -name '*Evaluation*.dmg' -print -quit 2>/dev/null || true)"
  if [ -n "$inner" ]; then
    m2="$(mktemp -d /tmp/gluon-gptk2.XXXXXX)"
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$m2" "$inner"
    SRC="$m2"
  fi
fi

redist="$(find "$SRC" -maxdepth 3 -type d -path '*/redist/lib' -print -quit 2>/dev/null || true)"
ext="$(find "$SRC" -maxdepth 4 -type d -path '*/lib/external' -print -quit 2>/dev/null || true)"

rm -rf "$DEST"
if [ -n "$redist" ]; then
  mkdir -p "$DEST"
  ditto "$redist" "$DEST"
elif [ -n "$ext" ]; then
  mkdir -p "$DEST/external"
  ditto "$ext" "$DEST/external"
else
  echo "ERROR: no redist/lib or lib/external folder found in the toolkit" >&2
  exit 1
fi

# Move Wine's own d3d12.dll out of lib/wine/ so WINEDLLPATH can select GPTK cleanly.
for arch in x86_64-windows i386-windows; do
  if [ -f "$DIST/lib/wine/$arch/d3d12.dll" ]; then
    mkdir -p "$DIST/lib/wined3d/$arch"
    mv -f "$DIST/lib/wine/$arch/d3d12.dll" "$DIST/lib/wined3d/$arch/d3d12.dll"
  fi
done

echo "Imported the Direct3D runtime from your toolkit into $DEST"
echo "Select it with GLUON_D3D12=d3dmetal (default) or GLUON_D3D11=d3dmetal."
