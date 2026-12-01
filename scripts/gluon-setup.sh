#!/bin/bash
# Locates (or builds, in a repo checkout) the native `gluon-setup` executable and runs it with the given arguments.
# Used by install-steam.sh and import-gptk.sh. In a staged runtime (Gluon.app) the binary sits next to this script.
set -euo pipefail
SD="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SD/.." && pwd)"
export GLUON_ROOT="$ROOT"
BIN=""
for c in "$SD/gluon-setup" "$ROOT/dist/gluon/scripts/gluon-setup" "${GLUON_RUNTIME:+$GLUON_RUNTIME/scripts/gluon-setup}"; do
  [ -n "$c" ] && [ -x "$c" ] && { BIN="$c"; break; }
done
if [ -z "$BIN" ] && [ -f "$ROOT/components/app/Package.swift" ]; then
  command -v swift >/dev/null || { echo "ERROR: swift not found (install the Xcode command line tools)" >&2; exit 1; }
  mkdir -p "$ROOT/build/logs"
  echo "==> Building gluon-setup (components/app)" >&2
  ( cd "$ROOT/components/app" && swift build -c release --arch arm64 --product gluon-setup --scratch-path "$ROOT/build/setup-swift" ) \
    >"$ROOT/build/logs/gluon-setup-swift.log" 2>&1 || { tail -n 20 "$ROOT/build/logs/gluon-setup-swift.log" >&2; echo "ERROR: swift build failed" >&2; exit 1; }
  BIN="$(cd "$ROOT/components/app" && swift build -c release --arch arm64 --product gluon-setup --scratch-path "$ROOT/build/setup-swift" --show-bin-path)/gluon-setup"
fi
[ -x "$BIN" ] || { echo "ERROR: gluon-setup not found. Run ./scripts/build.sh first." >&2; exit 1; }
exec "$BIN" "$@"
