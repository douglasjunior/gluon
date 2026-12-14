#!/bin/bash
# Imports the user's own Game Porting Toolkit into Gluon's data folder, ~/Library/Application Support/gluon/gptk
# (GLUON_APP_SUPPORT moves the data folder). Thin shim over the native Swift `gluon-setup import-gptk` (ADR 0022).
# Nothing is downloaded and nothing from the toolkit is committed or shipped (ADR 0032).
#
# Usage: ./scripts/import-gptk.sh <path-to-GPTK .dmg or extracted folder>
#        ./scripts/import-gptk.sh --open   (opens Apple's download page in your browser)
set -euo pipefail

main() {
  exec "$(dirname "${BASH_SOURCE[0]}")/gluon-setup.sh" import-gptk "$@"
}

main "$@"
