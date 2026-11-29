#!/bin/bash
# Imports the user's own Game Porting Toolkit runtime into dist/gluon/lib/gptk/.
# Usage: ./scripts/import-gptk.sh <path-to-GPTK .dmg or extracted folder>
#        ./scripts/import-gptk.sh --open   (opens Apple's download page in your browser)
# Nothing is downloaded and nothing from the toolkit is ever committed (lib/gptk/ is gitignored).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/dist/gluon/lib/gptk"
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
[ -n "$SRC" ] || { sed -n '2,5p' "$0"; exit 2; }
[ -e "$SRC" ] || { echo "ERROR: $SRC not found" >&2; exit 1; }

mnt=""
cleanup() { [ -z "$mnt" ] || hdiutil detach -quiet "$mnt" || true; }
trap cleanup EXIT

if [ -f "$SRC" ] && [[ "$SRC" == *.dmg ]]; then
  mnt="$(mktemp -d /tmp/gluon-gptk.XXXXXX)"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mnt" "$SRC"
  SRC="$mnt"
fi

ext="$(find "$SRC" -type d -path '*lib/external' -print -quit 2>/dev/null || true)"
[ -n "$ext" ] || { echo "ERROR: no lib/external folder found in the toolkit" >&2; exit 1; }

mkdir -p "$DEST"
ditto "$ext" "$DEST"
echo "Imported the Direct3D runtime from your toolkit into $DEST"
echo "Select it with GLUON_D3D12=d3dmetal (or GLUON_D3D11=d3dmetal)."
