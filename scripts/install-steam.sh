#!/bin/bash
# Interactive installer for Gluon in macOS Steam.
# Never modifies Steam.app or ~/Library/Application Support/Steam without explicit [y/N] consent.
#
# Usage: ./scripts/install-steam.sh [--runtime <dir>] [--dry-run] [--skip-gptk] [--yes] [--uninstall-enabler]
#                                   [--with-wine11] [--uninstall-wine11]
#   --runtime <dir>     the Gluon runtime to register (default: the runtime this script lives in when run from a
#                       staged runtime's scripts/ dir, else $GLUON_RUNTIME, else dist/gluon). Gluon.app passes
#                       its Contents/Resources/runtime.
#   --with-wine11       also link dist/gluon-wine11 as the optional "Gluon (Wine 11)" tool (upstream Wine 11,
#                       built with ./scripts/build.sh --wine=upstream)
#   --set-default       also edit Steam's config.vdf (Steam must be quit; backed up first): maps games still on the
#                       legacy ids "gluon"/"gluon-wine11" to the new ids and makes Gluon the global Steam Play
#                       default (the picker's "Default" entry; applies only to titles without a macOS build)
#   --uninstall-wine11  remove only the Wine 11 symlinks (gluon_proton_wine11 and legacy gluon-wine11)
#
# Internal tool ids contain "proton" on purpose (Steam only maps Cloud path roots into the prefix for tools
# whose name contains it); display names stay "Gluon" / "Gluon (Wine 11)". Legacy links "gluon" and
# "gluon-wine11" are removed on install and on uninstall so the picker never shows two "Gluon" entries.
# Runs with the stock macOS /bin/bash 3.2 and base-system tools only (plutil/PlistBuddy/codesign/pgrep); the
# native steam-compat-map (or the embedded Python, runtime/python, in the Python layout) is used when present, never a python3 from PATH.
set -euo pipefail

SD="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SD/.." && pwd)"
if [ -x "$ROOT/bin/wine" ]; then DIST="$ROOT"; else DIST="${GLUON_RUNTIME:-$ROOT/dist/gluon}"; fi
STEAM_COMPAT="$HOME/Library/Application Support/Steam/compatibilitytools.d"
TARGET="$STEAM_COMPAT/gluon_proton"
LEGACY="$STEAM_COMPAT/gluon"
DIST11="$ROOT/dist/gluon-wine11"
TARGET11="$STEAM_COMPAT/gluon_proton_wine11"
LEGACY11="$STEAM_COMPAT/gluon-wine11"
STEAM_APP="/Applications/Steam.app"
PLIST="$STEAM_APP/Contents/Info.plist"
PLIST_BAK="$HOME/Library/Application Support/gluon/Info.plist.before-gluon"
ENABLER_DST="$STEAM_APP/Contents/MacOS/libgluon_enabler.dylib"
SIG_DST="$HOME/Library/Application Support/notproton/signatures/macos.arm64"

DRY_RUN=0
SKIP_GPTK=0
AUTO_YES=0
UNINSTALL=0
WITH_WINE11=0
UNINSTALL_WINE11=0
SET_DEFAULT=0
while [ $# -gt 0 ]; do
  arg="$1"; shift
  case "$arg" in
    --runtime) [ $# -gt 0 ] || { echo "ERROR: --runtime needs a directory" >&2; exit 2; }
               DIST="$(cd "$1" 2>/dev/null && pwd)" || { echo "ERROR: runtime $1 not found" >&2; exit 1; }
               shift ;;
    --dry-run) DRY_RUN=1 ;;
    --skip-gptk) SKIP_GPTK=1 ;;
    --yes) AUTO_YES=1 ;;
    --uninstall-enabler) UNINSTALL=1 ;;
    --with-wine11) WITH_WINE11=1 ;;
    --uninstall-wine11) UNINSTALL_WINE11=1 ;;
    --set-default) SET_DEFAULT=1 ;;
  esac
done

ENABLER_SRC="$DIST/lib/libgluon_enabler.dylib"
SIG_SRC="$DIST/share/signatures/macos.arm64"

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
  elif { [ -L "$TARGET11" ] || [ -L "$LEGACY11" ]; } && ask "   Remove symlinks $TARGET11 and $LEGACY11 (whichever exist)?"; then
    if [ -L "$TARGET11" ]; then rm -f "$TARGET11"; fi
    if [ -L "$LEGACY11" ]; then rm -f "$LEGACY11"; fi
    say "   Removed the Wine 11 tool link(s) (dist/gluon-wine11 is untouched)."
  else
    say "   Nothing removed (no symlink at $TARGET11, or declined)."
  fi
  exit 0
fi

if [ "$UNINSTALL" = 1 ]; then
  say "Removing the Gluon tool links (new and legacy ids)"
  if [ "$DRY_RUN" = 1 ]; then
    echo "[dry-run] would remove symlinks $TARGET, $LEGACY, $TARGET11, $LEGACY11 (those that exist)"
  elif ask "   Remove the Gluon symlinks from compatibilitytools.d?"; then
    for l in "$TARGET" "$LEGACY" "$TARGET11" "$LEGACY11"; do if [ -L "$l" ]; then rm -f "$l"; fi; done
  fi
  say "Restoring Steam.app to its original state"
  if [ "$DRY_RUN" = 1 ]; then
    echo "[dry-run] would restore $PLIST_BAK (or clear DYLD_INSERT_LIBRARIES), remove $ENABLER_DST, re-sign $STEAM_APP, and clear gluon_proton from config.vdf"
    exit 0
  fi
  if ask "   Restore $PLIST from backup and remove $ENABLER_DST?"; then
    if [ -f "$PLIST_BAK" ]; then
      mv -f "$PLIST_BAK" "$PLIST"
    elif grep -q 'libgluon_enabler.dylib' "$PLIST" 2>/dev/null; then
      /usr/libexec/PlistBuddy -c "Delete :LSEnvironment:DYLD_INSERT_LIBRARIES" "$PLIST" 2>/dev/null || true
    fi
    rm -f "$ENABLER_DST"
    codesign -f -s - "$STEAM_APP"
    say "   Restored Steam.app."
  fi
  CFG="$HOME/Library/Application Support/Steam/config/config.vdf"
  if [ -f "$CFG" ] && ! pgrep -x steam_osx >/dev/null; then
    say "Clearing Gluon mappings from config.vdf"
    if [ -x "$SD/steam-compat-map" ]; then
      "$SD/steam-compat-map" --rename gluon_proton= --rename gluon_proton_wine11= || true
    elif [ -f "$SD/steam-compat-map.py" ]; then
      PY="$DIST/python/bin/python3"; [ -x "$PY" ] || PY=python3
      "$PY" -I "$SD/steam-compat-map.py" --rename gluon_proton= --rename gluon_proton_wine11= || true
    fi
  fi
  exit 0
fi

[ -x "$DIST/gluon" ] || { echo "ERROR: $DIST/gluon not found. Run ./scripts/build.sh first (or pass --runtime)." >&2; exit 1; }

if [ "$SKIP_GPTK" = 0 ]; then
  say "1. Check DirectX 12 (GPTK / D3DMetal)"
  if [ -d "$DIST/lib/gptk" ] || [ -d "${GLUON_GPTK_DIR:-$HOME/Library/Application Support/gluon/gptk}" ]; then
    say "   GPTK runtime is already imported."
  else
    say "   GPTK is NOT imported yet (required for most modern DirectX 12 games)."
    if ask "   Open Apple's Game Porting Toolkit download page in your browser now?"; then
      "$SD/import-gptk.sh" --open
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
  if [ -L "$LEGACY" ]; then
    rm -f "$LEGACY"
    say "   Removed legacy link $LEGACY (games mapped to the old id \"gluon\" must be re-selected, or remapped to gluon_proton)."
  fi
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
      [ -L "$LEGACY11" ] && { rm -f "$LEGACY11"; say "   Removed legacy link $LEGACY11"; }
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

if [ "$SET_DEFAULT" = 1 ]; then
  say "4. Make Gluon the Steam Play default and migrate legacy tool ids in config.vdf"
  if [ "$DRY_RUN" = 1 ]; then
    echo "[dry-run] would run: steam-compat-map --set-default gluon_proton --rename gluon=gluon_proton --rename gluon-wine11=gluon_proton_wine11"
  elif pgrep -x steam_osx >/dev/null; then
    say "   Steam is running; quit it (Steam > Quit Steam), then re-run with --set-default. Skipped."
  elif ask "   Edit $HOME/Library/Application Support/Steam/config/config.vdf (backup is made first)?"; then
    # Staged runtime: scripts/steam-compat-map is the native binary (or an sh wrapper around the embedded Python).
    # Dev tree: fall back to the Python script.
    if [ -x "$SD/steam-compat-map" ]; then
      "$SD/steam-compat-map" --set-default gluon_proton \
        --rename gluon=gluon_proton --rename gluon-wine11=gluon_proton_wine11
    else
      PY="$DIST/python/bin/python3"; [ -x "$PY" ] || PY=python3
      "$PY" -I "$SD/steam-compat-map.py" --set-default gluon_proton \
        --rename gluon=gluon_proton --rename gluon-wine11=gluon_proton_wine11
    fi
  else
    say "   Skipped config.vdf edit."
  fi
fi
