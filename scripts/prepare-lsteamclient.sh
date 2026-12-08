#!/bin/bash
# Fetches Valve's pinned Proton lsteamclient source (via sbom.cdx.json / scripts/deps.sh),
# caches the extracted tree by commit, applies patches/lsteamclient/*.patch, and installs it
# into Wine's dlls/lsteamclient/ so configure (patches/wine-cx/register-lsteamclient.patch) generates
# its Makefile. Called by scripts/build.sh right after the Wine source is extracted.
#
# Usage: scripts/prepare-lsteamclient.sh [--print-tree]
# Environment: WINE_SRC (Wine source tree), WORK (extract cache), TREE (assembled tree).
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly WINE_SRC="${WINE_SRC:-$ROOT/third_party/wine-cx}"
readonly PATCHES_DIR="$ROOT/patches/lsteamclient"

DIE_PREFIX="prepare-lsteamclient"

usage() {
  comment_block <<'EOF'
Fetches Valve's pinned Proton lsteamclient source, applies Gluon's patches/lsteamclient/*.patch
series, and syncs it into Wine's dlls/lsteamclient/.

Usage:
  scripts/prepare-lsteamclient.sh [--print-tree]
EOF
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

assemble_tree() {
  local base="$1" tree="$2" p applied=0
  rm -rf "$tree"
  mkdir -p "$(dirname "$tree")"
  cp -c -R "$base" "$tree" 2>/dev/null || cp -R "$base" "$tree"

  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    patch -p1 -d "$tree" --batch --forward --fuzz=0 -s <"$p"
    applied=$((applied + 1))
  done < <(find "$PATCHES_DIR" -maxdepth 1 -name '*.patch' -print | LC_ALL=C sort)

  [[ "$applied" -gt 0 ]] || die "no patches found in $PATCHES_DIR"
  sed -n 's/^[[:space:]]*\([A-Za-z0-9_]*\.cpp\)[[:space:]]*\\*$/\1/p' "$tree/Makefile.in" | LC_ALL=C sort \
    >"$tree/.gluon-cpp-sources.txt"
  log "assembled $tree with $applied Gluon patches"
}

main() {
  local commit work tree tarball base count
  commit="$("$ROOT/scripts/deps.sh" get proton-lsteamclient version)"
  work="${WORK:-$ROOT/build/lsteamclient-src/$commit}"
  tree="${TREE:-$work/tree}"

  case "${1:-}" in
    "") ;;
    --print-tree) printf '%s\n' "$tree"; exit 0 ;;
    -h | --help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac

  tarball="$ROOT/build/dl/proton-$commit.tar.gz"
  base="$work/base"

  "$ROOT/scripts/deps.sh" fetch proton-lsteamclient "$tarball" >/dev/null
  extract_baseline "$tarball" "$base"
  count=$(find "$base" -type f | wc -l | tr -d ' ')
  log "baseline ready: Proton $commit, $count files"
  assemble_tree "$base" "$tree"

  mkdir -p "$WINE_SRC/dlls/lsteamclient"
  rsync -a --delete "$tree/" "$WINE_SRC/dlls/lsteamclient/"
  # Wine makedep compiles all SOURCES into PE DLLs; keep only .c in Wine's Makefile.in.
  local makefile_in="$WINE_SRC/dlls/lsteamclient/Makefile.in"
  grep -v '\.cpp' "$makefile_in" >"$makefile_in.tmp" || true
  mv "$makefile_in.tmp" "$makefile_in"
}

main "$@"
