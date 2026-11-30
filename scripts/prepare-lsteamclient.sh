#!/bin/bash
# Fetches NotProton's lsteamclient tree (Proton source, built locally, never committed) and copies it into
# the Wine source as dlls/lsteamclient/, so the patched configure (patches/wine-cx/gluon-build.patch)
# can generate its Makefile. Called by scripts/build.sh right after the Wine source is extracted.
#
# The assembly mirrors third_party/NotProton/lsteamclient/fetch.sh step for step, but without python3
# (fetch.sh only needs it to compute the baseline digest). The pins (PROTON_COMMIT, BASELINE_DIGEST) and
# the `authored` list are read from fetch.sh itself, so they stay single-sourced in the submodule.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WINE_SRC="${WINE_SRC:-$ROOT/third_party/wine-cx}"
NP="$ROOT/third_party/NotProton"
LSC_TREE="$NP/build/lsteamclient"

# sha256 over, for each file in pathlib order, sha256(relpath) then sha256(bytes), as raw digests.
# pathlib sorts by path components, so '/' must sort before every other character (map it to \001).
lsc_digest() {
  local dir="$1" p sep
  sep=$(printf '\001')
  (
    cd "$dir"
    find . \( -type f -o -type l \) -print | sed 's|^\./||' | while IFS= read -r p; do
      [ -f "$p" ] && printf '%s\n' "$p"
    done | tr '/' "$sep" | LC_ALL=C sort | tr "$sep" '/' | while IFS= read -r p; do
      printf '%s' "$p" | shasum -a 256 | cut -c1-64
      shasum -a 256 <"$p" | cut -c1-64
    done | tr -d '\n' | xxd -r -p | shasum -a 256 | cut -c1-64
  )
}

lsc_fetch() {
  local here="$NP/lsteamclient" fetch="$NP/lsteamclient/fetch.sh"
  local repo="$NP" commit digest work tree authored f got count
  commit=$(sed -n 's/^PROTON_COMMIT=\${PROTON_COMMIT:-\([0-9a-f]*\)}$/\1/p' "$fetch")
  digest=$(sed -n 's/^BASELINE_DIGEST=\${BASELINE_DIGEST:-\([0-9a-f]*\)}$/\1/p' "$fetch")
  [ -n "$commit" ] && [ -n "$digest" ] || { echo "==> cannot read pins from $fetch" >&2; exit 1; }
  commit="${PROTON_COMMIT:-$commit}"
  digest="${BASELINE_DIGEST:-$digest}"
  work="${WORK:-$repo/scratch/proton-lsc}"
  tree="${TREE:-$LSC_TREE}"
  # authored="a\nb\nc" block: first line starts with authored=", last ends with ".
  authored=$(awk '/^authored="/{s=1; sub(/^authored="/,"")} s{ e=/"[[:space:]]*$/; sub(/"[[:space:]]*$/,""); print; if(e) exit }' "$fetch")
  [ -n "$authored" ] || { echo "==> cannot read authored list from $fetch" >&2; exit 1; }

  local tarball="$work/proton-$commit.tar.gz" base="$work/lsteamclient"
  if [ ! -d "$base" ]; then
    mkdir -p "$work"
    if [ ! -f "$tarball" ]; then
      echo "==> fetching Proton $commit"
      curl -fsSL -o "$tarball.part" "https://codeload.github.com/ValveSoftware/Proton/tar.gz/$commit"
      mv "$tarball.part" "$tarball"
    fi
    echo "==> extracting lsteamclient"
    rm -rf "$base.part"; mkdir -p "$base.part"
    tar xzf "$tarball" -C "$base.part" --strip-components=2 "*/lsteamclient/"
    mv "$base.part" "$base"
  fi

  got=$(lsc_digest "$base")
  if [ "$got" != "$digest" ]; then
    echo "==> baseline digest mismatch for Proton $commit" >&2
    echo "    expected $digest" >&2
    echo "    got      $got" >&2
    echo "    the cached tree is not the pinned commit; delete $work to refetch." >&2
    exit 1
  fi
  count=$(find "$base" -type f | wc -l | tr -d ' ')
  echo "==> baseline verified: Proton $commit, $count files"

  rm -rf "$tree"
  mkdir -p "$(dirname "$tree")"
  cp -c -R "$base" "$tree" 2>/dev/null || cp -R "$base" "$tree"

  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -f "$here/$f" ] || { echo "==> authored file missing: $f" >&2; exit 1; }
    [ -f "$tree/$f" ] || { echo "==> $f is not in Valve's tree, so it is not an overlay" >&2; exit 1; }
    cp -f "$here/$f" "$tree/$f"
  done <<<"$authored"

  mkdir "$tree/steamworks_sdk_165x"
  for f in steamtypes.h steamclientpublic.h steamnetworkingtypes.h steamuniverse.h; do
    cp "$tree/steamworks_sdk_165/$f" "$tree/steamworks_sdk_165x/"
  done
  cp "$here/steamworks_sdk_165x/isteamnetworkingsocketsserialized.h" "$tree/steamworks_sdk_165x/"
  patch -p1 -d "$tree" --forward -s <"$here/serialized005.patch"
  echo "==> assembled $tree with $(printf '%s\n' "$authored" | grep -c .) authored files over it"
}

[ -d "$LSC_TREE" ] || lsc_fetch
mkdir -p "$WINE_SRC/dlls/lsteamclient"
rsync -a --delete "$LSC_TREE/" "$WINE_SRC/dlls/lsteamclient/"
# Wine makedep compiles all SOURCES into PE DLLs; keep only .c in Wine's Makefile.in.
MK="$WINE_SRC/dlls/lsteamclient/Makefile.in"
grep -v '\.cpp' "$MK" >"$MK.tmp" || true
mv "$MK.tmp" "$MK"
