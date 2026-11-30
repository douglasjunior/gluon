#!/bin/bash
# Prints the input hash (sha256) of the prebuilt runtime, i.e. of everything that determines `./scripts/build.sh`'s
# output (dist/gluon, the "cx" variant). The runtime release tag is `runtime-<first 12 hex>`.
#
# Usage: scripts/runtime-hash.sh [--list]
#   --list   print the hashed manifest (mode, content hash, path) instead of its hash, for debugging
#
# Inputs (derived from what build.sh, build-gnutls.sh, stage-graphics.sh, build-steam.sh, build-samples.sh and
# prepare-lsteamclient.sh read):
#   - the SBOM components used by the cx build (scripts/deps.sh hash): Wine CX source, DXMT, DXVK, vkd3d-proton,
#     nettle, GnuTLS and the NotProton/Dobby submodule commits. python-standalone is NOT an input: it is only
#     embedded later by stage-runtime.sh (and not at all with --swift-launcher). wine-upstream is the other variant.
#   - git-tracked files, by content (working tree, not mtimes), sorted: the build scripts, patches/wine-cx, the native
#     C components, the Python launcher and the manifests copied into dist/gluon, and the submodule gitlinks.
#   - RUNTIME_FORMAT below. Bump it to force a rebuild when nothing else changed (for example a pack format change,
#     or a toolchain change on the GitHub runner image that should invalidate old runtimes).
# NOT inputs (the Swift app, tests, docs, workflows, stage-runtime.sh, package-app.sh) so app-only changes reuse the runtime.
# Deterministic across machines: needs only git, jq, shasum, sort.
set -euo pipefail

RUNTIME_FORMAT=1

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMPONENTS="wine-cx dxmt dxvk vkd3d-proton nettle gnutls notproton dobby"
INPUT_PATHS="
scripts/build.sh scripts/build-gnutls.sh scripts/build-steam.sh scripts/build-samples.sh
scripts/stage-graphics.sh scripts/prepare-lsteamclient.sh scripts/deps.sh scripts/runtime-hash.sh
patches/wine-cx
components/overlay-glfix components/lsteamclient-compat components/steam-shim
launcher/gluon manifests
third_party/NotProton third_party/dobby
"
case "${1:-}" in ""|--list) ;; *) sed -n '2,5p' "$0"; exit 2 ;; esac
cd "$ROOT"

manifest() {
  echo "gluon-runtime-format $RUNTIME_FORMAT"
  echo "components $("$ROOT/scripts/deps.sh" hash $COMPONENTS)"
  local p entries mode sha path
  for p in $INPUT_PATHS; do
    entries="$(git ls-files -s -- "$p")"
    [ -n "$entries" ] || { echo "runtime-hash.sh: no tracked files match '$p'" >&2; exit 1; }
    printf '%s\n' "$entries"
  done | LC_ALL=C sort -t "$(printf '\t')" -k2 -u | while IFS="$(printf '\t')" read -r meta path; do
    mode="${meta%% *}"; sha="$(printf '%s' "$meta" | cut -d' ' -f2)"
    # Files: hash the working-tree content (equals the committed blob in CI). Gitlinks (submodules): the commit.
    [ "$mode" = 160000 ] || sha="$(shasum -a 256 "$path" | cut -d' ' -f1)"
    printf '%s %s %s\n' "$mode" "$sha" "$path"
  done
}

if [ "${1:-}" = "--list" ]; then manifest; else manifest | shasum -a 256 | cut -d' ' -f1; fi
