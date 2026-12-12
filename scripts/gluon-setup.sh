#!/bin/bash
# Locates (or builds, in a repo checkout) the native `gluon-setup` executable and runs it with the given arguments.
# Used by install-steam.sh, import-gptk.sh and fetch-legacycompat.sh. In a staged runtime (Gluon.app) the binary sits
# next to this script.
#
# Usage: scripts/gluon-setup.sh <gluon-setup arguments...>
#
# Self-contained on purpose: this script is copied into the staged runtime (see stage-runtime.sh), where scripts/lib
# does not exist.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
readonly ROOT

die() {
  echo "ERROR: $*" >&2
  exit 1
}

# Repo checkout: always an incremental build, so it never runs a stale copy (e.g. an older build's
# dist/gluon/scripts/gluon-setup). Prints the path of the built binary.
build_from_source() {
  local package_dir="$ROOT/components/app" logfile="$ROOT/build/logs/gluon-setup-swift.log"
  local swift_args=(-c release --arch arm64 --product gluon-setup --scratch-path "$ROOT/build/setup-swift")
  command -v swift >/dev/null || die "swift not found (install the Xcode command line tools)"
  mkdir -p "$ROOT/build/logs"
  echo "==> Building gluon-setup (components/app)" >&2
  (cd "$package_dir" && swift build "${swift_args[@]}") >"$logfile" 2>&1 || {
    tail -n 20 "$logfile" >&2
    die "swift build failed"
  }
  echo "$(cd "$package_dir" && swift build "${swift_args[@]}" --show-bin-path)/gluon-setup"
}

# Staged runtime: the binary next to this script. Repo checkout: built from source.
locate_binary() {
  if [[ -x "$SCRIPT_DIR/gluon-setup" ]]; then
    echo "$SCRIPT_DIR/gluon-setup"
  elif [[ -f "$ROOT/components/app/Package.swift" ]]; then
    build_from_source
  fi
}

main() {
  local bin
  export GLUON_ROOT="$ROOT"
  bin="$(locate_binary)"
  [[ -x "$bin" ]] || die "gluon-setup not found. Run ./scripts/build.sh first."
  exec "$bin" "$@"
}

main "$@"
