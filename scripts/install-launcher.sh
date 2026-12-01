#!/bin/bash
# Builds the native Swift launcher (components/launcher, release, arm64) and installs it into a runtime tree:
#   <dir>/gluon                      the Steam-facing launcher (toolmanifest.vdf: "/gluon %verb%")
#   <dir>/scripts/steam-compat-map   offline Steam config.vdf compatibility-mapping editor
#   <dir>/scripts/gluon-setup        CLI of the native setup steps (components/app, product gluon-setup; behind install-steam.sh
#                                     and import-gptk.sh, ADR 0022)
# Used by build.sh (dist/gluon, dev) and stage-runtime.sh (the app's runtime), so both have the same layout. The
# launcher and gluon-setup are deliberately not part of the prebuilt-runtime hash (scripts/runtime-hash.sh): it is always built from source here.
#
# Usage: scripts/install-launcher.sh <runtime dir>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "${1:-}" in ""|-h|--help) sed -n '2,10p' "$0"; exit 2 ;; esac
OUT="$1"
LOGS="$ROOT/build/logs"
mkdir -p "$LOGS" "$OUT/scripts"
[ -f "$ROOT/components/launcher/Package.swift" ] || { echo "ERROR: components/launcher missing" >&2; exit 1; }
command -v swift >/dev/null || { echo "ERROR: swift not found (install the Xcode command line tools)" >&2; exit 1; }
echo "==> Building the native launcher (components/launcher, release, arm64)"
( cd "$ROOT/components/launcher" && swift build -c release --arch arm64 >"$LOGS/launcher-swift.log" 2>&1 ) \
  || { tail -n 20 "$LOGS/launcher-swift.log"; echo "ERROR: swift build failed (see $LOGS/launcher-swift.log)" >&2; exit 1; }
BIN="$(cd "$ROOT/components/launcher" && swift build -c release --arch arm64 --show-bin-path)"
install -m 755 "$BIN/gluon" "$OUT/gluon"
install -m 755 "$BIN/steam-compat-map" "$OUT/scripts/steam-compat-map"
echo "==> Building gluon-setup (components/app, release, arm64)"
( cd "$ROOT/components/app" && swift build -c release --arch arm64 --product gluon-setup --scratch-path "$ROOT/build/setup-swift" >"$LOGS/gluon-setup-swift.log" 2>&1 ) \
  || { tail -n 20 "$LOGS/gluon-setup-swift.log"; echo "ERROR: gluon-setup build failed (see $LOGS/gluon-setup-swift.log)" >&2; exit 1; }
SETUP_BIN="$(cd "$ROOT/components/app" && swift build -c release --arch arm64 --product gluon-setup --scratch-path "$ROOT/build/setup-swift" --show-bin-path)"
install -m 755 "$SETUP_BIN/gluon-setup" "$OUT/scripts/gluon-setup"
