#!/bin/bash
# Lists Steamworks interface versions exported by the installed steamclient.dylib vs wrapped by lsteamclient.
#
# Usage: scripts/steam-interfaces.sh [--steamclient <path>] [--help]
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

STEAMCLIENT="${HOME}/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib"

usage() {
  comment_block <<'EOF'
Lists Steamworks interface versions exported by the installed steamclient.dylib vs wrapped by lsteamclient.

Usage: scripts/steam-interfaces.sh [--steamclient <path>] [--help]
  --steamclient   path to Steam's steamclient.dylib
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --help | -h) usage; exit 0 ;;
      --steamclient) STEAMCLIENT="$2"; shift ;;
      *) unknown_argument "$1" ;;
    esac
    shift
  done
}

find_lsteamclient_src() {
  local dir
  if [[ -d "$ROOT/third_party/wine-cx/dlls/lsteamclient" ]]; then
    echo "$ROOT/third_party/wine-cx/dlls/lsteamclient"
    return 0
  fi
  dir="$("$ROOT/scripts/prepare-lsteamclient.sh" --print-tree)"
  [[ -d "$dir" ]] || die "lsteamclient source not found (run ./scripts/prepare-lsteamclient.sh or ./scripts/build.sh)"
  echo "$dir"
}

main() {
  parse_args "$@"
  [[ -f "$STEAMCLIENT" ]] || die "steamclient.dylib not found at $STEAMCLIENT"
  local lsc_src exported wrapped
  lsc_src="$(find_lsteamclient_src)"
  mkdir -p "$ROOT/build"
  exported="$(mktemp "${TMPDIR:-$ROOT/build}/gluon-sc-ifaces.XXXXXX")"
  wrapped="$(mktemp "${TMPDIR:-$ROOT/build}/gluon-lsc-ifaces.XXXXXX")"
  trap 'rm -f "$exported" "$wrapped"' EXIT

  strings -arch arm64 "$STEAMCLIENT" | grep -E '^Steam[A-Za-z]+[0-9]{3}$' | sort -u >"$exported"
  grep -rhoE 'Steam[A-Za-z]+[0-9]{3}' "$lsc_src" 2>/dev/null | sort -u >"$wrapped"

  log "Steamclient interfaces: $(wc -l <"$exported" | tr -d ' '), wrapped in lsteamclient: $(wc -l <"$wrapped" | tr -d ' ')"
  log "--- Wrapped (in both) ---"
  comm -12 "$exported" "$wrapped"
  log "--- Unwrapped (in steamclient.dylib only) ---"
  comm -23 "$exported" "$wrapped"
}

main "$@"
