#!/bin/bash
# Single reader of dependency pins. Archives live in sbom.cdx.json (CycloneDX 1.6); git dependencies are
# git submodules under third_party/ (their commit is the submodule gitlink; the SBOM only mirrors it for licensing).
#
# Usage:
#   scripts/deps.sh get <name> <url|sha256|version|license|file>
#   scripts/deps.sh fetch <name> <dest>     download if missing, verify SHA-256 (fails loudly), print dest
#   scripts/deps.sh check                   validate the SBOM against itself and the submodules
#   scripts/deps.sh hash <name>...          stable SHA-256 over the selected components (cache keys)
#   scripts/deps.sh sync                    rewrite submodule versions in the SBOM from the git gitlinks (after a bump)
# Requires jq (preinstalled on macOS 15 and GitHub runners). Bash 3.2 compatible.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SBOM="${GLUON_SBOM:-$ROOT/sbom.cdx.json}"
command -v jq >/dev/null || { echo "deps.sh: jq is required" >&2; exit 1; }
[ -f "$SBOM" ] || { echo "deps.sh: $SBOM not found" >&2; exit 1; }

die() { echo "deps.sh: $*" >&2; exit 1; }

comp() { # name -> component JSON (fails if unknown)
  local c
  c="$(jq -c --arg n "$1" '.components[] | select(.name == $n)' "$SBOM")"
  [ -n "$c" ] || die "unknown component '$1' in $SBOM"
  printf '%s\n' "$c"
}

get() { # name field
  local c v
  c="$(comp "$1")"
  case "$2" in
    url)     v="$(printf '%s' "$c" | jq -r '[.externalReferences[]? | select(.type == "distribution" or .type == "vcs") | .url][0] // empty')" ;;
    sha256)  v="$(printf '%s' "$c" | jq -r '[.hashes[]? | select(.alg == "SHA-256") | .content][0] // empty')" ;;
    version) v="$(printf '%s' "$c" | jq -r '.version // empty')" ;;
    license) v="$(printf '%s' "$c" | jq -r '[.licenses[]? | (.license.id // .expression)] | join(" ")')" ;;
    file)    v="$(printf '%s' "$c" | jq -r '[.externalReferences[]? | select(.type == "distribution") | .url][0] // empty')"
             v="$(basename "$v" | sed 's/%2B/+/g')" ;;
    path)    v="$(printf '%s' "$c" | jq -r '[.properties[]? | select(.name == "gluon:path") | .value][0] // empty')" ;;
    *) die "unknown field '$2' (url|sha256|version|license|file|path)" ;;
  esac
  [ -n "$v" ] || die "component '$1' has no $2"
  printf '%s\n' "$v"
}

sha_of() { shasum -a 256 "$1" | cut -d' ' -f1; }

fetch() { # name dest
  local name="$1" dest="$2" url sha got
  url="$(get "$name" url)"; sha="$(get "$name" sha256)"
  mkdir -p "$(dirname "$dest")"
  if [ ! -f "$dest" ]; then
    echo "==> Downloading $name $(get "$name" version)" >&2
    curl -fL --retry 3 -o "$dest.part" "$url" || { rm -f "$dest.part"; die "download failed: $url"; }
    mv "$dest.part" "$dest"
  fi
  got="$(sha_of "$dest")"
  [ "$got" = "$sha" ] || die "SHA-256 mismatch for $name ($dest): got $got, expected $sha (delete the file to re-download)"
  printf '%s\n' "$dest"
}

check() {
  local bad=0 name kind path ver sha url head
  [ "$(jq -r '.bomFormat + " " + .specVersion' "$SBOM")" = "CycloneDX 1.6" ] || { echo "FAIL: not a CycloneDX 1.6 BOM" >&2; bad=1; }
  while IFS= read -r name; do
    kind="$(jq -r --arg n "$name" '.components[] | select(.name == $n) | [.properties[]? | select(.name == "gluon:kind") | .value][0] // ""' "$SBOM")"
    ver="$(jq -r --arg n "$name" '.components[] | select(.name == $n) | .version // ""' "$SBOM")"
    url="$(jq -r --arg n "$name" '.components[] | select(.name == $n) | [.externalReferences[]? | .url][0] // ""' "$SBOM")"
    case "$kind" in
      archive)
        sha="$(jq -r --arg n "$name" '.components[] | select(.name == $n) | [.hashes[]? | select(.alg == "SHA-256") | .content][0] // ""' "$SBOM")"
        [ -n "$url" ] || { echo "FAIL: $name: no distribution URL" >&2; bad=1; }
        printf '%s' "$sha" | grep -Eq '^[0-9a-f]{64}$' || { echo "FAIL: $name: missing or malformed SHA-256" >&2; bad=1; }
        [ -n "$ver" ] || { echo "FAIL: $name: no version" >&2; bad=1; }
        ;;
      submodule)
        path="$(get "$name" path)"
        head="$(git -C "$ROOT" ls-tree HEAD "$path" 2>/dev/null | awk '$2 == "commit" { print $3 }')"
        [ -n "$head" ] || { echo "FAIL: $name: $path is not a submodule in HEAD" >&2; bad=1; continue; }
        [ "$head" = "$ver" ] || { echo "FAIL: $name: SBOM version $ver != submodule gitlink $head (run scripts/deps.sh sync)" >&2; bad=1; }
        # Also compare with the index (a staged submodule bump not yet committed).
        idx="$(git -C "$ROOT" ls-files -s "$path" | awk '$1 == "160000" { print $2 }')"
        [ "$idx" = "$ver" ] || { echo "FAIL: $name: SBOM version $ver != index gitlink $idx (run scripts/deps.sh sync)" >&2; bad=1; }
        git -C "$ROOT/$path" rev-parse --git-dir >/dev/null 2>&1 || { echo "FAIL: $name: $path is not initialised (git submodule update --init)" >&2; bad=1; continue; }
        [ "$(git -C "$ROOT/$path" rev-parse HEAD)" = "$ver" ] || { echo "FAIL: $name: checkout of $path is not at $ver" >&2; bad=1; }
        ;;
      *) echo "FAIL: $name: missing or unknown gluon:kind property ('$kind')" >&2; bad=1 ;;
    esac
  done <<EOF
$(jq -r '.components[].name' "$SBOM")
EOF
  # Every submodule in .gitmodules must be listed in the SBOM.
  if [ -f "$ROOT/.gitmodules" ]; then
    git -C "$ROOT" config -f .gitmodules --get-regexp '^submodule\..*\.path$' | awk '{print $2}' | while IFS= read -r p; do
      jq -e --arg p "$p" '[.components[] | select(any(.properties[]?; .name == "gluon:path" and .value == $p))] | length > 0' "$SBOM" >/dev/null \
        || { echo "FAIL: submodule $p is not listed in the SBOM" >&2; exit 1; }
    done || bad=1
  fi
  if [ "$bad" = 0 ]; then echo "deps.sh check: OK ($(jq '.components | length' "$SBOM") components)"; else exit 1; fi
}

hash_cmd() { # names...
  [ $# -gt 0 ] || die "hash needs at least one component name"
  local n
  for n in "$@"; do comp "$n" | jq -S -c .; done | shasum -a 256 | cut -d' ' -f1
}

sync() { # rewrite version and purl of every submodule component from the index gitlink (keeps jq's 2-space layout)
  local name path commit tmp changed=0
  tmp="$(mktemp)"
  while IFS= read -r name; do
    path="$(get "$name" path)"
    commit="$(git -C "$ROOT" ls-files -s "$path" | awk '$1 == "160000" { print $2 }')"
    [ -n "$commit" ] || die "$name: $path is not a submodule in the index"
    jq --arg n "$name" --arg c "$commit" \
      '(.components[] | select(.name == $n)) |= (.version = $c | if .purl then .purl |= sub("@[0-9a-f]{40}$"; "@" + $c) else . end)' \
      "$SBOM" >"$tmp"
    if ! cmp -s "$tmp" "$SBOM"; then cat "$tmp" >"$SBOM"; echo "deps.sh sync: $name -> $commit"; changed=1; fi
  done <<EOF2
$(jq -r '.components[] | select(any(.properties[]?; .name == "gluon:kind" and .value == "submodule")) | .name' "$SBOM")
EOF2
  rm -f "$tmp"
  [ "$changed" = 1 ] || echo "deps.sh sync: already up to date"
}

cmd="${1:-}"; [ $# -eq 0 ] || shift
case "$cmd" in
  get)   [ $# -eq 2 ] || die "usage: get <name> <field>"; get "$1" "$2" ;;
  fetch) [ $# -eq 2 ] || die "usage: fetch <name> <dest>"; fetch "$1" "$2" ;;
  check) check ;;
  hash)  hash_cmd "$@" ;;
  sync)  sync ;;
  *) sed -n '2,11p' "$0"; exit 2 ;;
esac
