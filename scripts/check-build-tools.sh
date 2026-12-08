#!/bin/bash
# Checks that the Homebrew build tools CI installed are the pinned versions, so a toolchain change that would alter
# the shipped Wine DLLs and runtime is a deliberate edit here, not a side effect of a Homebrew update.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# formula and version as `brew list --versions` prints it (a _N suffix is Homebrew's revision).
readonly PINS="
mingw-w64 14.0.0_3
bison 3.8.2
flex 2.7.17
pkgconf 3.0.11
cmake 4.5.1
zstd 1.6.0
"

usage() {
  comment_block <<'USAGE'
Checks that the Homebrew build tools CI installed are the pinned versions.

Usage: ./scripts/check-build-tools.sh [--list] [formula...]
  --list     print the formulae (all, or the ones named) for `brew install`
  formula... check only these (default: all)
To update a tool, install the new version and put what `brew list --versions <formula>` prints here.
USAGE
}

main() {
  local list=0 wanted=() formula version installed failed=0
  for arg in "$@"; do
    case "$arg" in
      --list) list=1 ;;
      -h | --help) usage; exit 0 ;;
      -*) unknown_argument "$arg" ;;
      *) wanted+=("$arg") ;;
    esac
  done
  while read -r formula version; do
    [[ -n "$formula" ]] || continue
    if [[ ${#wanted[@]} -gt 0 && " ${wanted[*]} " != *" $formula "* ]]; then continue; fi
    if [[ "$list" == 1 ]]; then echo "$formula"; continue; fi
    installed="$(brew list --versions "$formula" 2>/dev/null | awk '{print $2}')"
    if [[ "$installed" != "$version" ]]; then
      echo "check-build-tools.sh: $formula is '${installed:-not installed}', pinned $version" >&2
      failed=1
    fi
  done <<< "$PINS"
  exit "$failed"
}

main "$@"
