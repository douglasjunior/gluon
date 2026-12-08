#!/bin/bash
# Checks that the MinGW toolchain CI installed is the pinned version. MinGW compiles the Wine DLLs CI builds and strips
# the DLLs the release ships, so its version changes shipped bytes; Homebrew cannot install an older one, so a new
# release must be a deliberate edit here. The script is a runtime-hash input, so that edit also rebuilds the runtime.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# As `brew list --versions mingw-w64` prints it (the _N suffix is Homebrew's revision).
readonly MINGW_PIN="14.0.0_3"

main() {
  [[ $# -eq 0 ]] || bad_usage "usage: $0 (no arguments)"
  local installed
  installed="$(brew list --versions mingw-w64 2>/dev/null | awk '{print $2}')"
  [[ "$installed" == "$MINGW_PIN" ]] || die "mingw-w64 is '${installed:-not installed}', pinned $MINGW_PIN"
}

main "$@"
