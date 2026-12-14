#!/bin/bash
# Stages Wine's add-ons from the pinned releases into dist/gluon/share/wine/<kind>/<release>/, the shared installs Wine
# looks for in its data directory before it offers to download them, so a prefix never asks:
#   - Wine Mono: the .NET Framework replacement for managed code and mixed-mode executables
#     (dlls/mscoree/metahost.c, get_mono_path_datadir).
#   - Wine Gecko, 32-bit and 64-bit: the Gecko engine behind mshtml and ieframe, for programs that embed an HTML view
#     (dlls/mshtml/nsembed.c, find_wine_gecko_datadir).
# Releases are downloaded into build/dl/ and verified against the SHA-256 pins in sbom.cdx.json (via scripts/deps.sh).
#
# Usage: scripts/stage-wine-addons.sh        (environment: DIST selects the runtime tree, default dist/gluon; VARIANT selects the Mono pin)
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly DL="$ROOT/build/dl"
readonly DEPS="$ROOT/scripts/deps.sh"
readonly ADDONS="${DIST:-$ROOT/dist/gluon}/share/wine"

# stage_release <kind> <component> <release>: installs the component's archive as share/wine/<kind>/<release>/ (the
# directory the archive holds). It is skipped when the installed copy was made from the pinned archive: its stamp is
# the archive's SHA-256.
stage_release() {
  local kind="$1" component="$2" release="$3" sha target archive part
  sha="$("$DEPS" get "$component" sha256)"
  target="$ADDONS/$kind/$release"
  if [[ "$(cat "$target/.gluon-stamp" 2>/dev/null || true)" == "$sha" ]]; then
    return 0
  fi
  log "$release"
  archive="$("$DEPS" fetch "$component" "$DL/$("$DEPS" get "$component" file)")"
  part="$ADDONS/$kind/.part"
  rm -rf "$part"
  mkdir -p "$part"
  tar xJf "$archive" -C "$part"
  [[ -d "$part/$release" ]] || { rm -rf "$part"; die "$archive has no $release/"; }
  printf '%s\n' "$sha" >"$part/$release/.gluon-stamp"
  rm -rf "$target"
  mv "$part/$release" "$target"
  rm -rf "$part"
}

# prune_kind <kind> <release>...: removes the releases of a kind that are not pinned any more (a bumped pin otherwise
# leaves the old one in the runtime).
prune_kind() {
  local kind="$1" dir keep release
  shift
  for dir in "$ADDONS/$kind"/*; do
    [[ -e "$dir" ]] || continue
    keep=0
    for release in "$@"; do [[ "$(basename "$dir")" == "$release" ]] && keep=1; done
    [[ "$keep" == 1 ]] || rm -rf "$dir"
  done
}

# Wine CX 26.3 expects Wine Mono 10.4.1 (wine-mono); Wine 12 arm64 expects 11.3.0 with arm64 PE binaries (wine-mono-arm64).
stage_mono() {
  local variant mono_component release
  variant="${VARIANT:-$(cat "${DIST:-$ROOT/dist/gluon}/share/gluon/variant" 2>/dev/null || echo cx)}"
  if [[ "$variant" == arm64 ]]; then
    mono_component="wine-mono-arm64"
  else
    mono_component="wine-mono"
  fi
  release="wine-mono-$("$DEPS" get "$mono_component" version)"
  prune_kind mono "$release"
  stage_release mono "$mono_component" "$release"
}

# One release per architecture: Wine loads the 32-bit Gecko for 32-bit processes and the 64-bit one for the others.
stage_gecko() {
  local x86 x86_64
  x86="wine-gecko-$("$DEPS" get wine-gecko-x86 version)-x86"
  x86_64="wine-gecko-$("$DEPS" get wine-gecko-x86_64 version)-x86_64"
  prune_kind gecko "$x86" "$x86_64"
  stage_release gecko wine-gecko-x86 "$x86"
  stage_release gecko wine-gecko-x86_64 "$x86_64"
}

main() {
  stage_mono
  stage_gecko
}

main "$@"
