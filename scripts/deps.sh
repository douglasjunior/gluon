#!/bin/bash
# Single reader of dependency pins. Archives live in sbom.cdx.json (CycloneDX 1.6); git dependencies are git submodules
# under third_party/ (their commit is the submodule gitlink; the SBOM only mirrors it for licensing).
#
# Usage: scripts/deps.sh get|fetch|check|hash|sync ... (run without arguments for the commands)
# Requires jq (preinstalled on macOS 15 and GitHub runners). Bash 3.2 compatible.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly SBOM="${GLUON_SBOM:-$ROOT/sbom.cdx.json}"
DIE_PREFIX="deps.sh"

usage() {
  comment_block <<'EOF'
Single reader of dependency pins. Archives live in sbom.cdx.json (CycloneDX 1.6); git dependencies are
git submodules under third_party/ (their commit is the submodule gitlink; the SBOM only mirrors it for licensing).

Usage:
  scripts/deps.sh get <name> <url|sha256|version|license|file|path|tag>
  scripts/deps.sh fetch <name> <dest>     download if missing (or copy another worktree's), verify SHA-256, print dest
  scripts/deps.sh check                   validate the SBOM against itself and the submodules
  scripts/deps.sh hash <name>...          stable SHA-256 over the selected components (cache keys)
  scripts/deps.sh sync                    rewrite submodule versions in the SBOM from the git gitlinks (after a bump)
Requires jq (preinstalled on macOS 15 and GitHub runners). Bash 3.2 compatible.
EOF
}

# component <name>: the component's JSON (fails if unknown).
component() {
  local c
  c="$(jq -c --arg n "$1" '.components[] | select(.name == $n)' "$SBOM")"
  [[ -n "$c" ]] || die "unknown component '$1' in $SBOM"
  printf '%s\n' "$c"
}

# component_query <name> <jq filter>: raw jq output of the filter applied to the component, without the unknown check.
component_query() {
  jq -r --arg n "$1" ".components[] | select(.name == \$n) | $2" "$SBOM"
}

# get_field <name> <field>: prints one pinned field of a component (fails if it has none).
get_field() {
  local c v
  c="$(component "$1")"
  case "$2" in
    url) v="$(printf '%s' "$c" | jq -r '[.externalReferences[]? | select(.type == "distribution" or .type == "vcs") | .url][0] // empty')" ;;
    sha256) v="$(printf '%s' "$c" | jq -r '[.hashes[]? | select(.alg == "SHA-256") | .content][0] // empty')" ;;
    version) v="$(printf '%s' "$c" | jq -r '.version // empty')" ;;
    license) v="$(printf '%s' "$c" | jq -r '[.licenses[]? | (.license.id // .license.name // .expression)] | join(" ")')" ;;
    file)
      v="$(printf '%s' "$c" | jq -r '[.externalReferences[]? | select(.type == "distribution") | .url][0] // empty')"
      v="$(basename "$v" | sed 's/%2B/+/g')"
      ;;
    path) v="$(printf '%s' "$c" | jq -r '[.properties[]? | select(.name == "gluon:path") | .value][0] // empty')" ;;
    tag) v="$(printf '%s' "$c" | jq -r '[.properties[]? | select(.name == "gluon:tag") | .value][0] // empty')" ;;
    *) die "unknown field '$2' (url|sha256|version|license|file|path|tag)" ;;
  esac
  [[ -n "$v" ]] || die "component '$1' has no $2"
  printf '%s\n' "$v"
}

# copy_from_worktree <dest> <sha256>: copies <dest>, a path inside this checkout, from the same place in another
# worktree where the file has <sha256>, and returns 1 when none has it.
copy_from_worktree() {
  local dest="$1" sha="$2" peer
  worktree_reuse_enabled || return 1
  [[ "$dest" == "$ROOT"/* ]] || return 1
  while IFS= read -r peer; do
    [[ -f "$peer/${dest#"$ROOT"/}" ]] || continue
    rm -f "$dest.part"
    clone_tree "$peer/${dest#"$ROOT"/}" "$dest.part" || continue
    if [[ "$(sha256_file "$dest.part")" == "$sha" ]] && mv "$dest.part" "$dest"; then
      return 0
    fi
  done < <(other_worktrees)
  rm -f "$dest.part"
  return 1
}

# fetch_archive <name> <dest>: unless dest exists, copies it from another worktree or downloads it; then verifies its
# SHA-256 and prints dest.
fetch_archive() {
  local name="$1" dest="$2" url sha got
  url="$(get_field "$name" url)"
  sha="$(get_field "$name" sha256)"
  mkdir -p "$(dirname "$dest")"
  if [[ ! -f "$dest" ]] && ! copy_from_worktree "$dest" "$sha"; then
    echo "==> Downloading $name $(get_field "$name" version)" >&2
    curl -fL --retry 3 -o "$dest.part" "$url" || { rm -f "$dest.part"; die "download failed: $url"; }
    mv "$dest.part" "$dest"
  fi
  got="$(sha256_file "$dest")"
  [[ "$got" == "$sha" ]] || die "SHA-256 mismatch for $name ($dest): got $got, expected $sha (delete the file to re-download)"
  printf '%s\n' "$dest"
}

# gitlink_in_head / gitlink_in_index <path>: commit recorded for a submodule path in HEAD or in the index.
gitlink_in_head() { git -C "$ROOT" ls-tree HEAD "$1" 2>/dev/null | awk '$2 == "commit" { print $3 }'; }
gitlink_in_index() { git -C "$ROOT" ls-files -s "$1" | awk '$1 == "160000" { print $2 }'; }

# check_component <name>: prints a FAIL line for every problem of one SBOM component; returns 1 if there was any.
check_component() {
  local name="$1" bad=0 kind ver url sha path head idx
  kind="$(component_query "$name" '[.properties[]? | select(.name == "gluon:kind") | .value][0] // ""')"
  ver="$(component_query "$name" '.version // ""')"
  url="$(component_query "$name" '[.externalReferences[]? | .url][0] // ""')"
  case "$kind" in
    archive)
      sha="$(component_query "$name" '[.hashes[]? | select(.alg == "SHA-256") | .content][0] // ""')"
      [[ -n "$url" ]] || { echo "FAIL: $name: no distribution URL" >&2; bad=1; }
      grep -Eq '^[0-9a-f]{64}$' <<< "$sha" || { echo "FAIL: $name: missing or malformed SHA-256" >&2; bad=1; }
      [[ -n "$ver" ]] || { echo "FAIL: $name: no version" >&2; bad=1; }
      ;;
    submodule)
      path="$(get_field "$name" path)" || { echo "FAIL: $name: no gluon:path property" >&2; return 1; }
      head="$(gitlink_in_head "$path")"
      [[ -n "$head" ]] || { echo "FAIL: $name: $path is not a submodule in HEAD" >&2; return 1; }
      [[ "$head" == "$ver" ]] || { echo "FAIL: $name: SBOM version $ver != submodule gitlink $head (run scripts/deps.sh sync)" >&2; bad=1; }
      # Also compare with the index (a staged submodule bump not yet committed).
      idx="$(gitlink_in_index "$path")"
      [[ "$idx" == "$ver" ]] || { echo "FAIL: $name: SBOM version $ver != index gitlink $idx (run scripts/deps.sh sync)" >&2; bad=1; }
      git -C "$ROOT/$path" rev-parse --git-dir >/dev/null 2>&1 \
        || { echo "FAIL: $name: $path is not initialised (git submodule update --init)" >&2; return 1; }
      [[ "$(git -C "$ROOT/$path" rev-parse HEAD)" == "$ver" ]] || { echo "FAIL: $name: checkout of $path is not at $ver" >&2; bad=1; }
      # A release tag, when the SBOM records one for the commit (for logs and licensing), must still name that commit.
      tag="$(component_query "$name" '[.properties[]? | select(.name == "gluon:tag") | .value][0] // ""')"
      if [[ -n "$tag" && "$(git -C "$ROOT/$path" rev-parse "refs/tags/$tag^{commit}" 2>/dev/null || true)" != "$ver" ]]; then
        echo "FAIL: $name: tag $tag is not commit $ver" >&2
        bad=1
      fi
      ;;
    *) echo "FAIL: $name: missing or unknown gluon:kind property ('$kind')" >&2; bad=1 ;;
  esac
  return "$bad"
}

check() {
  local bad=0 name
  [[ "$(jq -r '.bomFormat + " " + .specVersion' "$SBOM")" == "CycloneDX 1.6" ]] || { echo "FAIL: not a CycloneDX 1.6 BOM" >&2; bad=1; }
  while IFS= read -r name; do
    check_component "$name" || bad=1
  done <<<"$(jq -r '.components[].name' "$SBOM")"
  # Every submodule in .gitmodules must be listed in the SBOM.
  if [[ -f "$ROOT/.gitmodules" ]]; then
    git -C "$ROOT" config -f .gitmodules --get-regexp '^submodule\..*\.path$' | awk '{print $2}' | while IFS= read -r p; do
      jq -e --arg p "$p" '[.components[] | select(any(.properties[]?; .name == "gluon:path" and .value == $p))] | length > 0' "$SBOM" >/dev/null \
        || { echo "FAIL: submodule $p is not listed in the SBOM" >&2; exit 1; }
    done || bad=1
  fi
  if [[ "$bad" == 0 ]]; then
    echo "deps.sh check: OK ($(jq '.components | length' "$SBOM") components)"
  else
    exit 1
  fi
}

hash_components() {
  [[ $# -gt 0 ]] || die "hash needs at least one component name"
  local n
  for n in "$@"; do component "$n" | jq -S -c .; done | shasum -a 256 | cut -d' ' -f1
}

# sync: rewrites version and purl of every submodule component from the index gitlink (keeps jq's 2-space layout).
sync() {
  local name path commit tmp changed=0
  tmp="$(mktemp)"
  while IFS= read -r name; do
    path="$(get_field "$name" path)"
    commit="$(gitlink_in_index "$path")"
    [[ -n "$commit" ]] || die "$name: $path is not a submodule in the index"
    jq --arg n "$name" --arg c "$commit" \
      '(.components[] | select(.name == $n)) |= (.version = $c | if .purl then .purl |= sub("@[0-9a-f]{40}$"; "@" + $c) else . end)' \
      "$SBOM" >"$tmp"
    if ! cmp -s "$tmp" "$SBOM"; then
      cat "$tmp" >"$SBOM"
      echo "deps.sh sync: $name -> $commit"
      changed=1
    fi
  done <<<"$(jq -r '.components[] | select(any(.properties[]?; .name == "gluon:kind" and .value == "submodule")) | .name' "$SBOM")"
  rm -f "$tmp"
  [[ "$changed" == 1 ]] || echo "deps.sh sync: already up to date"
}

main() {
  require_tool jq "jq is required"
  [[ -f "$SBOM" ]] || die "$SBOM not found"

  local cmd="${1:-}"
  [[ $# -eq 0 ]] || shift
  case "$cmd" in
    get) [[ $# -eq 2 ]] || die "usage: get <name> <field>"; get_field "$1" "$2" ;;
    fetch) [[ $# -eq 2 ]] || die "usage: fetch <name> <dest>"; fetch_archive "$1" "$2" ;;
    check) check ;;
    hash) hash_components "$@" ;;
    sync) sync ;;
    *) usage; exit 2 ;;
  esac
}

main "$@"
