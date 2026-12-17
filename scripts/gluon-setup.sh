#!/bin/bash
# Builds the native `gluon-setup` CLI (components/app, product gluon-setup, ADR 0022) incrementally and runs it with
# the given arguments, so a checkout never runs a stale copy. Used by install-steam.sh, import-gptk.sh and
# fetch-legacycompat.sh. Gluon.app calls the same Swift code directly; the CLI does not ship.
#
# Usage: scripts/gluon-setup.sh <gluon-setup arguments...>
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# Prints the path of the built binary.
build_gluon_setup() {
  local logfile="$LOGS_DIR/gluon-setup-swift.log"
  local -a swift_args=(-c release --arch arm64 --product gluon-setup --scratch-path "$ROOT/build/setup-swift")
  require_tool swift "swift not found (install the Xcode command line tools)"
  mkdir -p "$LOGS_DIR"
  echo "==> Building gluon-setup (components/app)" >&2
  (cd "$ROOT/components/app" && swift build "${swift_args[@]}") >"$logfile" 2>&1 || {
    tail -n 20 "$logfile" >&2
    die "swift build failed (see $logfile)"
  }
  echo "$(cd "$ROOT/components/app" && swift build "${swift_args[@]}" --show-bin-path)/gluon-setup"
}

main() {
  local bin
  bin="$(build_gluon_setup)"
  exec "$bin" "$@"
}

main "$@"
