#!/bin/bash
# Registers this checkout's Gluon in macOS Steam: installs the tool (dist/tool, scripts/build-tool.sh) and links the
# built runtimes (dist/runtimes/<variant>, scripts/build.sh) into Gluon's data folder, optionally installs the
# reversible Steam Play enabler into Steam.app and edits config.vdf. Thin shim over `gluon-setup install` (GluonCore's
# SetupFlow, ADR 0022), which asks before it changes Steam.app or Steam's data.
#
# Usage: ./scripts/install-steam.sh [gluon-setup install options...]
#   Without --tool or --runtime it passes --tool dist/tool and one --runtime <variant>=dist/runtimes/<variant> for
#   each runtime that is built. Run `scripts/gluon-setup.sh install --help` for the options.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# Prints the default --tool and --runtime arguments, one per line.
default_sources() {
  local runtime
  [[ -x "$TOOL_DIST/gluon" ]] || die "$TOOL_DIST is not built; run ./scripts/build-tool.sh"
  printf '%s\n' --tool "$TOOL_DIST"
  for runtime in "$ROOT"/dist/runtimes/*; do
    [[ -x "$runtime/bin/wine" ]] || continue
    printf '%s\n' --runtime "$(basename "$runtime")=$runtime"
  done
}

main() {
  local arg
  local -a sources=()
  for arg in "$@"; do
    case "$arg" in --tool | --tool=* | --runtime | --runtime=*) exec "$ROOT/scripts/gluon-setup.sh" install "$@" ;; esac
  done
  while IFS= read -r arg; do sources+=("$arg"); done < <(default_sources)
  exec "$ROOT/scripts/gluon-setup.sh" install "${sources[@]}" "$@"
}

main "$@"
