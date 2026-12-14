#!/bin/bash
# Assembles the FEX source the arm64 variant builds: the pinned upstream FEX commit with the submodules its Windows
# build links statically, then FEX-darwin's patch queue in the order and with the SHA-256 its Darwin/provenance.json
# lists, then Gluon's patches/fex/*.patch. Every archive comes from sbom.cdx.json through scripts/deps.sh; nothing is
# cloned. Run by build-fex.sh, which owns the stamp of the result.
#
# Usage: scripts/prepare-fex.sh <FEX-darwin dir> <output dir>
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# shellcheck disable=SC2034 # read by die() in lib/common.sh
DIE_PREFIX="prepare-fex.sh"
readonly DL="$ROOT/build/dl"
readonly DEPS="$ROOT/scripts/deps.sh"
readonly GLUON_PATCHES="$ROOT/patches/fex"
# <SBOM component>:<directory in the FEX tree>: the submodules FEX's Windows targets compile in. Its other submodules
# (tests, Vulkan and DRM headers, jemalloc, tracy, vixl, zydis) are not used by those targets.
readonly SUBMODULES=(
  fex-fmt:External/fmt fex-range-v3:External/range-v3 fex-rpmalloc:External/rpmalloc
  fex-unordered-dense:External/unordered_dense fex-xxhash:External/xxhash fex-cpp-optparse:Source/Common/cpp-optparse
)

usage() {
  comment_block <<'EOF'
Assembles the FEX source the arm64 variant builds: the pinned upstream FEX commit with the submodules its Windows
build links statically, then FEX-darwin's patch queue in the order and with the SHA-256 its Darwin/provenance.json
lists, then Gluon's patches/fex/*.patch. Every archive comes from sbom.cdx.json through scripts/deps.sh; nothing is
cloned. Run by build-fex.sh, which owns the stamp of the result.

Usage: scripts/prepare-fex.sh <FEX-darwin dir> <output dir>
EOF
}

# extract_component <component> <dir>: fetches the component's archive and extracts it into <dir>, which it creates.
extract_component() {
  local component="$1" dir="$2" archive
  archive="$("$DEPS" fetch "$component" "$DL/$component-$("$DEPS" get "$component" version).tar.gz")"
  mkdir -p "$dir"
  tar -xzf "$archive" --strip-components=1 -C "$dir" || die "could not extract $archive"
}

# check_upstream <provenance.json>: the patch queue must be meant for the FEX commit sbom.cdx.json pins.
check_upstream() {
  local wanted pinned
  wanted="$(jq -r '.upstream.commit' "$1")"
  pinned="$("$DEPS" get fex version)"
  [[ "$wanted" == "$pinned" ]] || die "FEX-darwin applies to FEX $wanted, but sbom.cdx.json pins fex at $pinned"
}

# apply_patch <source dir> <patch>: git apply in a directory that is not a repository. The ceiling keeps git from
# finding this checkout above build/, which would make it apply the paths relative to the checkout instead.
apply_patch() {
  (cd "$1" && GIT_CEILING_DIRECTORIES="$(dirname "$1")" git apply --whitespace=nowarn "$2") || die "patch failed: $2"
}

# apply_darwin_patches <FEX-darwin dir> <source dir>
apply_darwin_patches() {
  local darwin="$1" src="$2" provenance="$1/Darwin/provenance.json" queue path sha
  queue="$darwin/$(jq -r '.patchDirectory' "$provenance")"
  while IFS=$'\t' read -r path sha; do
    [[ "$(sha256_file "$queue/$path")" == "$sha" ]] || die "SHA-256 mismatch for $queue/$path"
    apply_patch "$src" "$queue/$path"
  done < <(jq -r '.patches[] | [.path, .sha256] | @tsv' "$provenance")
}

main() {
  local darwin out part entry p
  case "${1:-}" in
    "" | -h | --help) usage; exit 2 ;;
  esac
  [[ $# -eq 2 ]] || bad_usage "usage: scripts/prepare-fex.sh <FEX-darwin dir> <output dir>"
  darwin="$(absolute_path "$1" "$PWD")"
  out="$(absolute_path "$2" "$PWD")"
  part="$out.part"
  [[ -f "$darwin/Darwin/provenance.json" ]] || die "$darwin has no Darwin/provenance.json"
  check_upstream "$darwin/Darwin/provenance.json"
  rm -rf "$part"
  extract_component fex "$part"
  for entry in "${SUBMODULES[@]}"; do
    rm -rf "${part:?}/${entry#*:}"
    extract_component "${entry%%:*}" "$part/${entry#*:}"
  done
  apply_darwin_patches "$darwin" "$part"
  for p in "$GLUON_PATCHES"/*.patch; do
    [[ -e "$p" ]] || continue
    apply_patch "$part" "$p"
  done
  rm -rf "$out"
  mv "$part" "$out"
}

main "$@"
