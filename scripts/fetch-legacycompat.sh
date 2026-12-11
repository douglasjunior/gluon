#!/bin/bash
# Fetches Valve's legacycompat files (Steam.dll for games with the original SteamStub copy protection) from Valve's
# client CDN into ~/Library/Application Support/gluon/legacycompat, where the launcher finds them. Thin shim over the
# native Swift `gluon-setup fetch-legacycompat` (ADR 0039).
# Usage: ./scripts/fetch-legacycompat.sh [--dry-run]
# Env: GLUON_APP_SUPPORT overrides the destination folder. Gluon.app does this during setup; nothing Valve provides is
# committed or shipped.
#
# Self-contained on purpose: this script is copied into the staged runtime (see stage-runtime.sh), where scripts/lib
# does not exist.
set -euo pipefail

main() {
  exec "$(dirname "${BASH_SOURCE[0]}")/gluon-setup.sh" fetch-legacycompat "$@"
}

main "$@"
