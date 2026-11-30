#!/bin/bash
# Builds the native Swift launcher (components/launcher, release, arm64) and installs it into a runtime tree:
#   <dir>/gluon                      the Steam-facing launcher (toolmanifest.vdf: "/gluon %verb%")
#   <dir>/scripts/steam-compat-map   offline Steam config.vdf compatibility-mapping editor
# Used by build.sh (dist/gluon, dev) and stage-runtime.sh (the app's runtime), so both have the same layout. The
# launcher is deliberately not part of the prebuilt-runtime hash (scripts/runtime-hash.sh): it is always built from source here.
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
