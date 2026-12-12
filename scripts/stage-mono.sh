#!/bin/bash
# Stages Wine Mono (the .NET Framework replacement Wine loads for managed code and for mixed-mode executables) from the
# pinned release into dist/gluon/share/wine/mono/wine-mono-<version>/. Wine looks for it there, in its data directory
# (dlls/mscoree/metahost.c, get_mono_path_datadir), so a prefix never asks to download it.
# The release is downloaded into build/dl/ and verified against the SHA-256 pin in sbom.cdx.json (via scripts/deps.sh).
# Gecko (mshtml) is not staged.
#
# Usage: scripts/stage-mono.sh        (environment: DIST selects the runtime tree, default dist/gluon)
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly DL="$ROOT/build/dl"
readonly DEPS="$ROOT/scripts/deps.sh"
readonly MONO_ROOT="${DIST:-$ROOT/dist/gluon}/share/wine/mono"

# The step is skipped when the installed copy was made from the pinned archive: its stamp is the archive's SHA-256.
main() {
  local version sha target archive
  version="$("$DEPS" get wine-mono version)"
  sha="$("$DEPS" get wine-mono sha256)"
  target="$MONO_ROOT/wine-mono-$version"
  if [[ "$(cat "$target/.gluon-stamp" 2>/dev/null || true)" == "$sha" ]]; then
    return 0
  fi
  log "Wine Mono $version"
  archive="$("$DEPS" fetch wine-mono "$DL/$("$DEPS" get wine-mono file)")"
  rm -rf "$MONO_ROOT" "$MONO_ROOT.part"
  mkdir -p "$MONO_ROOT.part"
  tar xJf "$archive" -C "$MONO_ROOT.part"
  [[ -d "$MONO_ROOT.part/wine-mono-$version" ]] || { rm -rf "$MONO_ROOT.part"; die "$archive has no wine-mono-$version/"; }
  printf '%s\n' "$sha" >"$MONO_ROOT.part/wine-mono-$version/.gluon-stamp"
  mv "$MONO_ROOT.part" "$MONO_ROOT"
}

main "$@"
