#!/bin/bash
# Interactive installer for Gluon in macOS Steam.
# Never modifies Steam.app or ~/Library/Application Support/Steam without explicit [y/N] consent.
#
# Usage: ./scripts/install-steam.sh [--dry-run] [--skip-gptk]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist/gluon"
STEAM_COMPAT="$HOME/Library/Application Support/Steam/compatibilitytools.d"
TARGET="$STEAM_COMPAT/gluon"
STEAM_APP="/Applications/Steam.app"
DRY_RUN=0
SKIP_GPTK=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --skip-gptk) SKIP_GPTK=1 ;;
  esac
done

say() { echo "==> $*"; }
ask() {
  local prompt="$1" ans=""
  if [ "$DRY_RUN" = 1 ]; then echo "[dry-run] would ask: $prompt"; return 1; fi
  read -r -p "$prompt [y/N] " ans
  [[ "$ans" =~ ^[Yy]$ ]]
}

[ -x "$DIST/gluon" ] || { echo "ERROR: dist/gluon not built yet. Run ./scripts/build.sh first." >&2; exit 1; }

if [ "$SKIP_GPTK" = 0 ]; then
  say "1. Check DirectX 12 (GPTK / D3DMetal)"
  if [ -d "$DIST/lib/gptk" ]; then
    say "   GPTK runtime is already imported in dist/gluon/lib/gptk/."
  else
    say "   GPTK is NOT imported yet (required for most modern DirectX 12 games)."
    if ask "   Open Apple's Game Porting Toolkit download page in your browser now?"; then
      "$ROOT/scripts/import-gptk.sh" --open
    else
      say "   You can import it anytime with: ./scripts/import-gptk.sh --open"
    fi
  fi
fi

say "2. Register Gluon in Steam compatibilitytools.d"
say "   Link: $TARGET -> $DIST"
if [ "$DRY_RUN" = 1 ]; then
  echo "[dry-run] would run: mkdir -p \"$STEAM_COMPAT\" && ln -sfn \"$DIST\" \"$TARGET\""
elif ask "   Create/update symlink $TARGET?"; then
  mkdir -p "$STEAM_COMPAT"
  ln -sfn "$DIST" "$TARGET"
  say "   Installed: $TARGET"
else
  say "   Skipped symlink creation."
fi

say "3. Check Steam.app enabler"
if [ -f "$STEAM_APP/Contents/MacOS/notproton.dylib" ]; then
  say "   Found existing enabler in $STEAM_APP/Contents/MacOS/notproton.dylib (untouched)."
  say "   Restart Steam, pick 'Gluon' under Game Properties -> Compatibility, and press Play."
else
  say "   No enabler dylib detected in $STEAM_APP/Contents/MacOS/."
  say "   Gluon's enabler is built at: $DIST/lib/libgluon_enabler.dylib"
fi
