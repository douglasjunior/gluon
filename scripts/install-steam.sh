#!/bin/bash
# Interactive installer for Gluon in macOS Steam.
# Never modifies Steam.app or ~/Library/Application Support/Steam without explicit [y/N] consent.
#
# Usage: ./scripts/install-steam.sh [--dry-run] [--skip-gptk] [--yes] [--uninstall-enabler]
#                                   [--with-wine11] [--uninstall-wine11]
#   --with-wine11       also link dist/gluon-wine11 as the optional "Gluon (Wine 11)" tool (upstream Wine 11,
#                       built with ./scripts/build.sh --wine=upstream)
#   --uninstall-wine11  remove only the gluon-wine11 symlink from compatibilitytools.d
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist/gluon"
STEAM_COMPAT="$HOME/Library/Application Support/Steam/compatibilitytools.d"
TARGET="$STEAM_COMPAT/gluon"
DIST11="$ROOT/dist/gluon-wine11"
TARGET11="$STEAM_COMPAT/gluon-wine11"
STEAM_APP="/Applications/Steam.app"
PLIST="$STEAM_APP/Contents/Info.plist"
PLIST_BAK="$HOME/Library/Application Support/gluon/Info.plist.before-gluon"
ENABLER_SRC="$DIST/lib/libgluon_enabler.dylib"
ENABLER_DST="$STEAM_APP/Contents/MacOS/libgluon_enabler.dylib"
SIG_SRC="$DIST/share/signatures/macos.arm64"
SIG_DST="$HOME/Library/Application Support/notproton/signatures/macos.arm64"

DRY_RUN=0
SKIP_GPTK=0
AUTO_YES=0
UNINSTALL=0
WITH_WINE11=0
UNINSTALL_WINE11=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --skip-gptk) SKIP_GPTK=1 ;;
    --yes) AUTO_YES=1 ;;
    --uninstall-enabler) UNINSTALL=1 ;;
    --with-wine11) WITH_WINE11=1 ;;
    --uninstall-wine11) UNINSTALL_WINE11=1 ;;
  esac
done

say() { echo "==> $*"; }
ask() {
  local prompt="$1" ans=""
  if [ "$DRY_RUN" = 1 ]; then echo "[dry-run] would ask: $prompt"; return 1; fi
  if [ "$AUTO_YES" = 1 ]; then return 0; fi
  read -r -p "$prompt [y/N] " ans
  [[ "$ans" =~ ^[Yy]$ ]]
}

if [ "$UNINSTALL_WINE11" = 1 ]; then
  say "Removing the optional Gluon (Wine 11) tool link"
  if [ "$DRY_RUN" = 1 ]; then
    echo "[dry-run] would remove symlink $TARGET11"
  elif [ -L "$TARGET11" ] && ask "   Remove symlink $TARGET11?"; then
    rm -f "$TARGET11"
    say "   Removed $TARGET11 (dist/gluon-wine11 is untouched)."
  else
    say "   Nothing removed (no symlink at $TARGET11, or declined)."
  fi
  exit 0
fi

if [ "$UNINSTALL" = 1 ]; then
  say "Restoring Steam.app to its original state"
  if [ "$DRY_RUN" = 1 ]; then
    echo "[dry-run] would restore $PLIST_BAK, remove $ENABLER_DST, and re-sign $STEAM_APP"
    exit 0
  fi
  if ask "   Restore $PLIST from backup and remove $ENABLER_DST?"; then
    [ -f "$PLIST_BAK" ] && mv -f "$PLIST_BAK" "$PLIST"
    rm -f "$ENABLER_DST"
    codesign -f -s - "$STEAM_APP"
    say "   Restored Steam.app."
  fi
  exit 0
fi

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

if [ "$WITH_WINE11" = 1 ]; then
  say "2b. Register Gluon (Wine 11) in Steam compatibilitytools.d (optional upstream Wine 11 variant)"
  if [ ! -x "$DIST11/gluon" ]; then
    say "   dist/gluon-wine11 is not built; run ./scripts/build.sh --wine=upstream first. Skipping."
  else
    say "   Link: $TARGET11 -> $DIST11"
    if [ "$DRY_RUN" = 1 ]; then
      echo "[dry-run] would run: mkdir -p \"$STEAM_COMPAT\" && ln -sfn \"$DIST11\" \"$TARGET11\""
    elif ask "   Create/update symlink $TARGET11?"; then
      mkdir -p "$STEAM_COMPAT"
      ln -sfn "$DIST11" "$TARGET11"
      say "   Installed: $TARGET11 (undo with: ./scripts/install-steam.sh --uninstall-wine11)"
    else
      say "   Skipped symlink creation."
    fi
  fi
fi

say "3. Enable Steam Play in Steam.app (reversible)"
say "   Because Steam.app uses macOS Hardened Runtime, enabling the Compatibility tab requires"
say "   backing up Info.plist, copying libgluon_enabler.dylib, setting LSEnvironment, and ad-hoc signing."
say "   (Alternatively, use './gluon-cli launch-steam' to try launching without modifying Steam.app.)"
if [ "$DRY_RUN" = 1 ]; then
  echo "[dry-run] would copy signatures to $SIG_DST"
  echo "[dry-run] would back up $PLIST -> $PLIST_BAK, copy $ENABLER_SRC -> $ENABLER_DST, set DYLD_INSERT_LIBRARIES, and codesign -f -s - $STEAM_APP"
elif ask "   Install reversible Steam Play enabler into $STEAM_APP?"; then
  [ -d "$SIG_SRC" ] && { mkdir -p "$SIG_DST"; cp -f "$SIG_SRC"/*.json "$SIG_DST/"; }
  mkdir -p "$(dirname "$PLIST_BAK")"
  if [ -f "$STEAM_APP/Contents/Info.plist.before-gluon" ]; then
    [ -f "$PLIST_BAK" ] || mv -f "$STEAM_APP/Contents/Info.plist.before-gluon" "$PLIST_BAK"
    rm -f "$STEAM_APP/Contents/Info.plist.before-gluon"
  fi
  [ -f "$PLIST_BAK" ] || cp -p "$PLIST" "$PLIST_BAK"
  cp -f "$ENABLER_SRC" "$ENABLER_DST"
  /usr/libexec/PlistBuddy -c "Add :LSEnvironment dict" "$PLIST" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Delete :LSEnvironment:DYLD_INSERT_LIBRARIES" "$PLIST" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :LSEnvironment:DYLD_INSERT_LIBRARIES string $ENABLER_DST" "$PLIST"
  codesign -f -s - "$STEAM_APP"
  say "   Enabler installed and Steam.app re-signed. (Undo anytime with: ./scripts/install-steam.sh --uninstall-enabler)"
else
  say "   Skipped modifying Steam.app."
fi
