#!/bin/bash
# Installer for Gluon in macOS Steam: registers the Gluon tool in Steam, optionally installs the reversible Steam Play
# enabler into Steam.app, edits config.vdf, and undoes all of it. Thin shim: the logic is native Swift (GluonCore's
# SteamSetup, ADR 0022) behind the `gluon-setup` executable. Never modifies Steam.app or Steam's data without consent.
#
# Usage: ./scripts/install-steam.sh [--runtime <dir>] [--dry-run] [--skip-gptk] [--yes] [--set-default]
#                                   [--with-wine11] [--uninstall-enabler] [--uninstall-wine11]
#   --runtime <dir>     the Gluon runtime to register (default: the runtime this script lives in when run from a
#                       staged runtime's scripts/ dir, else $GLUON_RUNTIME, else dist/gluon).
#   --with-wine11       also link dist/gluon-wine11 as the optional "Gluon (Wine 11)" tool
#                       (./scripts/build.sh --wine=upstream)
#   --set-default       also edit Steam's config.vdf (Steam must be quit; backed up first): legacy ids -> new ids and
#                       Gluon becomes the global Steam Play default (only for titles without a macOS build)
#   --uninstall-wine11  remove only the Wine 11 symlinks;  --uninstall-enabler  undo everything (restore Steam.app)
#
# Self-contained on purpose: this script is copied into the staged runtime (see stage-runtime.sh), where scripts/lib
# does not exist.
set -euo pipefail

main() {
  exec "$(dirname "${BASH_SOURCE[0]}")/gluon-setup.sh" install-steam "$@"
}

main "$@"
