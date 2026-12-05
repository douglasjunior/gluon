#!/bin/bash
# Imports the user's own Game Porting Toolkit runtime into dist/gluon/lib/gptk/ (repo layout) or, for a staged runtime,
# into ~/Library/Application Support/gluon/gptk. Thin shim over the native Swift `gluon-setup import-gptk` (ADR 0022).
# Usage: ./scripts/import-gptk.sh [--dist <dir>] <path-to-GPTK .dmg or extracted folder>
#        ./scripts/import-gptk.sh --open   (opens Apple's download page in your browser)
# Env: GLUON_GPTK_DIR overrides the destination. Nothing is downloaded and nothing from the toolkit is committed.
#
# Self-contained on purpose: this script is copied into the staged runtime (see stage-runtime.sh), where scripts/lib
# does not exist.
set -euo pipefail

main() {
  exec "$(dirname "${BASH_SOURCE[0]}")/gluon-setup.sh" import-gptk "$@"
}

main "$@"
