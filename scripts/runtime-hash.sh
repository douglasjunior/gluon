#!/bin/bash
# Prints the input hash (sha256) of the prebuilt runtime, i.e. of everything that determines `./scripts/build.sh`'s
# output (dist/gluon, the "cx" variant). The runtime release tag is `runtime-<first 12 hex>`.
#
# Usage: scripts/runtime-hash.sh [--list]
#   --list   print the hashed manifest (mode, content hash, path) instead of its hash, for debugging
#
# Inputs (derived from what build.sh, build-wine-libs.sh, build-gstreamer.sh, stage-graphics.sh, stage-wine-addons.sh,
# build-steam.sh, build-samples.sh and prepare-lsteamclient.sh read):
#   - the SBOM components used by the cx build (scripts/deps.sh hash): Wine CX source, DXMT, DXVK, vkd3d-proton,
#     nettle, GnuTLS, FreeType, GStreamer with GLib and FFmpeg, Wine Mono, Wine Gecko, proton-lsteamclient and the
#     Dobby submodule commit. wine-upstream is the other variant.
#   - git-tracked files, by content (working tree, not mtimes), sorted: the build scripts and their shared library
#     (scripts/lib/common.sh, scripts/lib/build-prefix.sh), patches/wine-cx, the native C components and the manifests copied into dist/gluon, and
#     the submodule gitlinks.
#   - RUNTIME_FORMAT below. Bump it to force a rebuild when nothing else changed (for example a pack format change,
#     or a toolchain change on the GitHub runner image that should invalidate old runtimes).
# NOT inputs, so app-only changes reuse the runtime: the Swift launcher in components/launcher (stage-runtime.sh always
# rebuilds it from source), the Swift app, tests, docs, workflows, stage-runtime.sh and package-app.sh. The packaging
# scripts do source scripts/lib/common.sh, so a change to that file rebuilds the runtime even when it only matters to
# packaging; that is accepted, because the build scripts depend on it too (ADR 0024).
# Deterministic across machines: needs only git, jq, shasum, sort.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# scripts/runtime-artifact.sh reads this line with grep, so it must stay a plain `RUNTIME_FORMAT=<n>` assignment.
RUNTIME_FORMAT=2
readonly RUNTIME_FORMAT

readonly INPUT_PATHS="
scripts/build.sh scripts/build-wine-libs.sh scripts/build-gstreamer.sh scripts/build-steam.sh scripts/build-samples.sh
scripts/check-build-tools.sh
scripts/stage-graphics.sh scripts/stage-wine-addons.sh scripts/prepare-lsteamclient.sh scripts/deps.sh scripts/runtime-hash.sh
scripts/lib/common.sh scripts/lib/build-prefix.sh
patches/wine-cx patches/lsteamclient
components/native.mk components/enabler components/overlay-shim components/overlay-glfix components/overlay-loader components/lsteamclient
components/steam-shim components/shared
manifests
third_party/dobby
"
TAB="$(printf '\t')"
readonly TAB

usage() {
  comment_block <<'EOF'
Prints the input hash (sha256) of the prebuilt runtime, i.e. of everything that determines `./scripts/build.sh`'s
output (dist/gluon, the "cx" variant). The runtime release tag is `runtime-<first 12 hex>`.

Usage: scripts/runtime-hash.sh [--list]
EOF
}

# manifest: one line per input, "<mode> <content hash> <path>", sorted by path. Files are hashed by their
# working-tree content (equals the committed blob in CI); gitlinks (submodules) by their commit.
manifest() {
  echo "gluon-runtime-format $RUNTIME_FORMAT"
  echo "components $("$ROOT/scripts/deps.sh" hash "${GLUON_RUNTIME_COMPONENTS[@]}")"
  local p entries mode sha path meta
  for p in $INPUT_PATHS; do
    entries="$(git ls-files -s -- "$p")"
    [[ -n "$entries" ]] || { echo "runtime-hash.sh: no tracked files match '$p'" >&2; exit 1; }
    printf '%s\n' "$entries"
  done | LC_ALL=C sort -t "$TAB" -k2 -u | while IFS="$TAB" read -r meta path; do
    mode="${meta%% *}"
    sha="$(printf '%s' "$meta" | cut -d' ' -f2)"
    [[ "$mode" == 160000 ]] || sha="$(sha256_file "$path")"
    printf '%s %s %s\n' "$mode" "$sha" "$path"
  done
}

main() {
  case "${1:-}" in
    "" | --list) ;;
    *) usage; exit 2 ;;
  esac
  cd "$ROOT"
  if [[ "${1:-}" == "--list" ]]; then
    manifest
  else
    manifest | shasum -a 256 | cut -d' ' -f1
  fi
}

main "$@"
