#!/bin/bash
# Fetches Valve's pinned Proton lsteamclient source (via sbom.cdx.json / scripts/deps.sh),
# verifies the extracted tree digest, applies patches/lsteamclient/*.patch, and installs it
# into Wine's dlls/lsteamclient/ so configure (patches/wine-cx/gluon-build.patch) generates
# its Makefile. Called by scripts/build.sh right after the Wine source is extracted.
#
# Usage: scripts/prepare-lsteamclient.sh
# Environment: WINE_SRC (Wine source tree), BASELINE_DIGEST, WORK (extract cache),
#              TREE (assembled tree).
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly WINE_SRC="${WINE_SRC:-$ROOT/third_party/wine-cx}"
readonly PATCHES_DIR="$ROOT/patches/lsteamclient"
readonly DEFAULT_BASELINE_DIGEST="b286df1df46a70d9e2cc674676afcc6e08b1a56ce472e5add0932b86940657bf"
readonly LSC_WORK="${WORK:-$ROOT/build/lsteamclient-src}"
readonly LSC_TREE="${TREE:-$LSC_WORK/tree}"

DIE_PREFIX="prepare-lsteamclient"

usage() {
  comment_block <<'EOF'
Fetches Valve's pinned Proton lsteamclient source, verifies its digest, applies Gluon's
patches/lsteamclient/*.patch series, and syncs it into Wine's dlls/lsteamclient/.

Usage:
  scripts/prepare-lsteamclient.sh
EOF
}

# sha256 over, for each regular file in pathlib order, sha256(relpath) then sha256(bytes).
# pathlib sorts by path components, so '/' must sort before every other character (\001).
lsc_digest() {
  local dir="$1" p sep
  sep=$(printf '\001')
  (
    cd "$dir"
    find . \( -type f -o -type l \) -print | sed 's|^\./||' | while IFS= read -r p; do
      if [[ -f "$p" ]]; then printf '%s\n' "$p"; fi
    done | tr '/' "$sep" | LC_ALL=C sort | tr "$sep" '/' | while IFS= read -r p; do
      printf '%s' "$p" | shasum -a 256 | cut -c1-64
      shasum -a 256 <"$p" | cut -c1-64
    done | tr -d '\n' | xxd -r -p | shasum -a 256 | cut -c1-64
  )
}

extract_baseline() {
  local tarball="$1" base="$2"
  [[ ! -d "$base" ]] || return 0
  log "extracting lsteamclient"
  rm -rf "$base.part"
  mkdir -p "$base.part"
  tar xzf "$tarball" -C "$base.part" --strip-components=2 "*/lsteamclient/"
  mv "$base.part" "$base"
}

verify_baseline() {
  local commit="$1" digest="$2" work="$3" base="$4" got count
  got=$(lsc_digest "$base")
  if [[ "$got" != "$digest" ]]; then
    echo "==> baseline digest mismatch for Proton $commit" >&2
    echo "    expected $digest" >&2
    echo "    got      $got" >&2
    echo "    delete $work to re-extract." >&2
    exit 1
  fi
  count=$(find "$base" -type f | wc -l | tr -d ' ')
  log "baseline verified: Proton $commit, $count files"
}

assemble_tree() {
  local base="$1" tree="$2" f p applied=0
  rm -rf "$tree"
  mkdir -p "$(dirname "$tree")"
  cp -c -R "$base" "$tree" 2>/dev/null || cp -R "$base" "$tree"

  mkdir -p "$tree/steamworks_sdk_165x"
  for f in steamtypes.h steamclientpublic.h steamnetworkingtypes.h steamuniverse.h; do
    cp "$tree/steamworks_sdk_165/$f" "$tree/steamworks_sdk_165x/"
  done

  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    patch -p1 -d "$tree" --batch --forward -s <"$p"
    applied=$((applied + 1))
  done < <(find "$PATCHES_DIR" -maxdepth 1 -name '*.patch' -print | LC_ALL=C sort)

  [[ "$applied" -gt 0 ]] || die "no patches found in $PATCHES_DIR"
  log "assembled $tree with $applied Gluon patches"
}

lsc_prepare() {
  local commit digest tarball base
  commit="$("$ROOT/scripts/deps.sh" get proton-lsteamclient version)"
  digest="${BASELINE_DIGEST:-$DEFAULT_BASELINE_DIGEST}"
  tarball="$ROOT/build/dl/proton-$commit.tar.gz"
  base="$LSC_WORK/base"

  "$ROOT/scripts/deps.sh" fetch proton-lsteamclient "$tarball" >/dev/null
  extract_baseline "$tarball" "$base"
  verify_baseline "$commit" "$digest" "$LSC_WORK" "$base"
  assemble_tree "$base" "$LSC_TREE"
}

main() {
  case "${1:-}" in
    "") ;;
    -h | --help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
  lsc_prepare
  mkdir -p "$WINE_SRC/dlls/lsteamclient"
  rsync -a --delete "$LSC_TREE/" "$WINE_SRC/dlls/lsteamclient/"
  # Wine makedep compiles all SOURCES into PE DLLs; keep only .c in Wine's Makefile.in.
  local makefile_in="$WINE_SRC/dlls/lsteamclient/Makefile.in"
  grep -v '\.cpp' "$makefile_in" >"$makefile_in.tmp" || true
  mv "$makefile_in.tmp" "$makefile_in"
}

main "$@"
