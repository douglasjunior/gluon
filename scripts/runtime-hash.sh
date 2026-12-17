#!/bin/bash
# Prints the input hash (sha256) of a runtime variant: of everything that determines the runtime build.sh builds and
# stage-runtime.sh stages for it. Its release tag is `runtime-<variant>-<first 12 hex>` (scripts/runtime-artifact.sh).
#
# Usage: scripts/runtime-hash.sh [--variant cx|arm64] [--list | --format]
#   --variant  the variant (default cx)
#   --list     print the hashed manifest (mode, content hash, path) instead of its hash, for debugging
#   --format   print RUNTIME_FORMAT instead of the hash
#
# Inputs, per variant (derived from what build.sh and the scripts it runs, and stage-runtime.sh, read):
#   - the variant's SBOM components (runtime_components in scripts/lib/common.sh), by their pins.
#   - git-tracked files, by content (working tree, not mtimes), sorted: the build and staging scripts and their shared
#     libraries, the signing and packing of the published runtime (sign-runtime.sh, components/app/Runtime.entitlements
#     and runtime-artifact.sh), the variant's Wine patches (and for arm64 the FEX patches and scripts),
#     patches/lsteamclient, the native components the runtime holds, and the license files staged into it. Whoever
#     publishes a runtime, from whichever branch, therefore published what any other run with the same hash would.
#   - the variant's name and RUNTIME_FORMAT below: the runtime format, which the runtime catalog publishes with each
#     runtime and Gluon.app must run (RuntimeMarker.format in components/launcher, the Swift side's owner, which
#     scripts/lint.sh checks is the same number; ADR 0057). Bump both when a runtime needs a launcher or app that knows
#     its new layout, or to force a rebuild when nothing else changed (for example a toolchain change on the GitHub
#     runner image). Either way, a Gluon.app with the old number keeps its runtimes and asks the user to update it.
# NOT inputs, so changes to the tool or the app reuse the runtimes: the launcher, the enabler and the manifests
# (scripts/build-tool.sh), the Swift app and its Launcher.entitlements, tests, docs, workflows, ci-signing.sh (it only
# imports the certificate: the identity signs the same files either way), sign-catalog.sh and package-app.sh. The signature itself is
# not an input either: only signed and notarized runtimes are published (docs/RELEASING.md). The packaging scripts do
# source scripts/lib/common.sh, so a change to that file rebuilds the runtimes even when it only matters to packaging;
# that is accepted, because the build scripts depend on it too (ADR 0024).
# Deterministic across machines: needs only git, jq, shasum, sort.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

RUNTIME_FORMAT=4
readonly RUNTIME_FORMAT

readonly COMMON_INPUT_PATHS="
scripts/build.sh scripts/build-wine-libs.sh scripts/build-gstreamer.sh scripts/build-steam.sh scripts/check-build-tools.sh
scripts/stage-graphics.sh scripts/stage-wine-addons.sh scripts/prepare-lsteamclient.sh scripts/stage-runtime.sh
scripts/build-dxmt.sh scripts/build-llvm.sh patches/dxmt third_party/dxmt
scripts/deps.sh scripts/runtime-hash.sh scripts/lib/common.sh scripts/lib/build-prefix.sh
scripts/sign-runtime.sh scripts/runtime-artifact.sh components/app/Runtime.entitlements
patches/lsteamclient
components/native.mk components/overlay-shim components/overlay-glfix components/overlay-loader components/lsteamclient
components/steam-shim components/shared
LICENSE docs/LICENSES.md
"
readonly CX_INPUT_PATHS="patches/wine-cx"
readonly ARM64_INPUT_PATHS="patches/wine-arm64 patches/fex scripts/build-fex.sh scripts/prepare-fex.sh"
TAB="$(printf '\t')"
readonly TAB

LIST=0

usage() {
  comment_block <<'EOF'
Prints the input hash (sha256) of a runtime variant: of everything that determines the runtime build.sh builds and
stage-runtime.sh stages for it. Its release tag is `runtime-<variant>-<first 12 hex>` (scripts/runtime-artifact.sh).

Usage: scripts/runtime-hash.sh [--variant cx|arm64] [--list | --format]
  --variant  the variant (default cx)
  --list     print the hashed manifest (mode, content hash, path) instead of its hash, for debugging
  --format   print RUNTIME_FORMAT instead of the hash
EOF
}

# input_paths: the tracked paths the selected variant's runtime is built from.
input_paths() {
  echo "$COMMON_INPUT_PATHS"
  case "$VARIANT" in
    cx) echo "$CX_INPUT_PATHS" ;;
    arm64) echo "$ARM64_INPUT_PATHS" ;;
  esac
}

# manifest: one line per input, "<mode> <content hash> <path>", sorted by path. Files are hashed by their
# working-tree content (equals the committed blob in CI); gitlinks (submodules) by their commit.
manifest() {
  local -a components
  echo "gluon-runtime-format $RUNTIME_FORMAT"
  echo "variant $VARIANT"
  read -r -a components <<<"$(runtime_components "$VARIANT" | xargs)"
  echo "components $("$ROOT/scripts/deps.sh" hash "${components[@]}")"
  local p entries mode sha path meta
  for p in $(input_paths); do
    entries="$(git ls-files -s -- "$p")"
    [[ -n "$entries" ]] || { echo "runtime-hash.sh: no tracked files match '$p'" >&2; exit 1; }
    printf '%s\n' "$entries"
  done | LC_ALL=C sort -t "$TAB" -k2 -u | while IFS="$TAB" read -r meta path; do
    mode="${meta%% *}"
    sha="$(printf '%s' "$meta" | cut -d' ' -f2)"
    if [[ "$mode" != 160000 ]]; then
      [[ -f "$path" ]] || { echo "runtime-hash.sh: $path is tracked but missing (stage the change)" >&2; exit 1; }
      sha="$(sha256_file "$path")"
    fi
    printf '%s %s %s\n' "$mode" "$sha" "$path"
  done
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -h | --help) usage; exit 0 ;;
      --variant=*) use_variant "${1#--variant=}" ;;
      --variant) use_variant "${2:-}"; shift ;;
      --list) LIST=1 ;;
      --format) echo "$RUNTIME_FORMAT"; exit 0 ;;
      *) unknown_argument "$1" ;;
    esac
    shift
  done
}

main() {
  local listed
  parse_args "$@"
  cd "$ROOT"
  listed="$(manifest)"
  if [[ "$LIST" == 1 ]]; then
    printf '%s\n' "$listed"
  else
    printf '%s\n' "$listed" | shasum -a 256 | cut -d' ' -f1
  fi
}

main "$@"
