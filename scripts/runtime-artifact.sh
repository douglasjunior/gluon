#!/bin/bash
# Published runtimes: one per variant, content-addressed by scripts/runtime-hash.sh and stored as a GitHub pre-release
# tagged runtime-<variant>-<first 12 hex of the hash> holding gluon-runtime-<variant>-<hash>.tar.xz (top-level
# directory runtime/), its .sha256 and its CycloneDX SBOM (ADR 0021, ADR 0057). Gluon.app downloads them through the
# runtime catalog, whose runtimes.json this script writes (scripts/sign-catalog.sh signs it).
#
# Usage: scripts/runtime-artifact.sh [--variant cx|arm64] hash|exists|pack|fetch|publish|ensure ...
#        scripts/runtime-artifact.sh runtimes-json --runtime-format N --sequence N <variant>=<hash>... [--from-dir DIR]
#        (run without arguments for the commands)
# Environment: GH_TOKEN (gh), GITHUB_REPOSITORY (default: the repository gh sees), RUNTIME_HASH (override the hash),
#              RUNTIME_SHA (commit the release tag points to; default HEAD).
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

DIE_PREFIX="runtime-artifact.sh"
LOG_TO_STDERR=1

HASH="${RUNTIME_HASH:-}"

usage() {
  comment_block <<'EOF'
Published runtimes: one per variant, content-addressed by scripts/runtime-hash.sh and stored as a GitHub pre-release
tagged runtime-<variant>-<first 12 hex of the hash> holding gluon-runtime-<variant>-<hash>.tar.xz (top-level
directory runtime/), its .sha256 and its CycloneDX SBOM (ADR 0021, ADR 0057). Gluon.app downloads them through the
runtime catalog, whose runtimes.json this script writes (scripts/sign-catalog.sh signs it).

Usage (--variant defaults to cx):
  scripts/runtime-artifact.sh [--variant V] hash               print the variant's input hash
  scripts/runtime-artifact.sh [--variant V] exists [<hash>]    exit 0 if its release exists, with its assets
  scripts/runtime-artifact.sh [--variant V] pack <out-dir> [--src DIR]
                                    pack a staged, signed runtime (default build/runtime-stage/V/runtime) into
                                    <out-dir>: the .tar.xz, its .sha256 and the SBOM
  scripts/runtime-artifact.sh [--variant V] fetch <hash> [<dest>] [--from-dir DIR]
                                    download, verify and extract into <dest> (default dist/runtimes/V); --from-dir
                                    takes the files from a directory instead of the release (testing)
  scripts/runtime-artifact.sh [--variant V] publish <dir>      create the pre-release from the files pack wrote
  scripts/runtime-artifact.sh [--variant V] ensure             fetch the released runtime of the current hash into
                                    dist/runtimes/V, or build it there when it is not released
  scripts/runtime-artifact.sh runtimes-json --runtime-format N --sequence N <variant>=<hash>... [--from-dir DIR]
                                    print the catalog's runtimes.json for the released runtimes of those hashes: the
                                    sequence, and per runtime the URL, SHA-256 and size of its archive and the runtime
                                    format it was built with; --from-dir reads the archives from a directory
Environment: GH_TOKEN (gh), GITHUB_REPOSITORY (default: the repository gh sees), RUNTIME_HASH (override the hash),
             RUNTIME_SHA (commit the release tag points to; default HEAD).
The pack never contains the user's GPTK / D3DMetal.
EOF
}

# gh_ <gh arguments...>: gh, targeting $GITHUB_REPOSITORY when it is set.
gh_() {
  if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
    gh "$@" -R "$GITHUB_REPOSITORY"
  else
    gh "$@"
  fi
}

# repository: owner/name of the repository the releases live in.
repository() {
  if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
    echo "$GITHUB_REPOSITORY"
  else
    gh repo view --json nameWithOwner --jq .nameWithOwner
  fi
}

# die_cleaning <tmp dir> <message>: removes the temporary directory, then dies.
die_cleaning() {
  local tmp="$1"
  shift
  rm -rf "$tmp"
  die "$*"
}

# is_hash <value>: 0 if it looks like a full SHA-256 in hex.
is_hash() { grep -Eq '^[0-9a-f]{64}$' <<<"$1"; }

# load_hash: sets HASH (RUNTIME_HASH or scripts/runtime-hash.sh) and validates it.
load_hash() {
  [[ -n "$HASH" ]] || HASH="$("$ROOT/scripts/runtime-hash.sh" --variant="$VARIANT")"
  is_hash "$HASH" || die "bad hash '$HASH'"
}

# tag_of <variant> <hash>, base_of <variant> <hash>: the release tag and the asset base name.
tag_of() { printf 'runtime-%s-%s' "$1" "$(printf '%s' "$2" | cut -c1-12)"; }
base_of() { printf 'gluon-runtime-%s-%s' "$1" "$2"; }

# runtime_exists <hash>: 0 when the variant's published release has both the archive and its checksum. A draft, which
# is what an interrupted publish leaves, does not count.
runtime_exists() {
  local h="$1" base release
  base="$(base_of "$VARIANT" "$h")"
  release="$(gh_ release view "$(tag_of "$VARIANT" "$h")" --json isDraft,assets \
    --jq 'select(.isDraft | not) | .assets[].name' 2>/dev/null)" || return 1
  grep -qx "$base.tar.xz" <<<"$release" && grep -qx "$base.tar.xz.sha256" <<<"$release"
}

# STALE_DRAFT_SECONDS: how old a draft release must be to count as left over rather than being uploaded by a run that
# publishes the same runtime right now (an upload takes minutes).
readonly STALE_DRAFT_SECONDS=3600

# delete_stale_drafts <tag>: deletes the stale draft releases of the tag, which a publish that did not finish leaves
# behind and which would make a second release for the tag. The release API lists drafts only to a token that can
# write, which publishing needs anyway.
delete_stale_drafts() {
  local tag="$1" repo id
  repo="$(repository)"
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    log "Deleting the unfinished draft of $tag (release $id)"
    gh api -X DELETE "repos/$repo/releases/$id" >/dev/null || die "could not delete the draft release $id of $tag"
  done < <(gh api --paginate "repos/$repo/releases" --jq \
    ".[] | select(.draft and .tag_name == \"$tag\" and (now - (.created_at | fromdateiso8601)) > $STALE_DRAFT_SECONDS) | .id")
}

# write_runtime_sbom <out dir> <base name>: CycloneDX SBOM of the runtime: the components that went into it plus the
# input hash.
write_runtime_sbom() {
  local out="$1" base="$2"
  jq --arg h "$HASH" --arg v "$(printf '%s' "$HASH" | cut -c1-12)" --arg variant "$VARIANT" \
    --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg sha "$(cut -d' ' -f1 <"$out/$base.tar.xz.sha256")" \
    --arg fmt "$("$ROOT/scripts/runtime-hash.sh" --format)" \
    --argjson names "$(runtime_components "$VARIANT" | jq -R . | jq -s .)" '
    { bomFormat: "CycloneDX", specVersion: "1.6", version: 1,
      metadata: { timestamp: $t,
        component: { type: "application", "bom-ref": ("gluon-runtime-" + $variant),
          name: ("gluon-runtime-" + $variant), version: $v,
          description: ("Gluon runtime, " + $variant + " variant (scripts/build.sh --variant=" + $variant + ")"),
          hashes: [ { alg: "SHA-256", content: $sha } ],
          properties: [ { name: "gluon:runtime-variant", value: $variant },
            { name: "gluon:runtime-input-hash", value: $h }, { name: "gluon:runtime-format", value: $fmt } ] } },
      components: [ .components[] | select(.name as $n | $names | index($n)) ] }' "$ROOT/sbom.cdx.json" \
    >"$out/$base.cdx.json"
}

# pack_runtime <out dir> [src]: the archive's top-level directory is runtime/, whatever the source is called.
pack_runtime() {
  local out="$1" src="${2:-$ROOT/build/runtime-stage/$VARIANT/runtime}" base tarball name
  require_tool jq
  src="$(absolute_path "$src" "$PWD")"
  [[ -x "$src/bin/wine" ]] || die "$src is not a runtime (no bin/wine); run scripts/stage-runtime.sh"
  load_hash
  [[ "$(cat "$src/share/gluon/variant" 2>/dev/null)" == "$VARIANT" ]] || die "$src is not a $VARIANT runtime"
  [[ "$(cat "$src/share/gluon/runtime-hash" 2>/dev/null)" == "$HASH" ]] ||
    die "$src/share/gluon/runtime-hash is not $HASH: stage it again (scripts/stage-runtime.sh --variant=$VARIANT)"
  base="$(base_of "$VARIANT" "$HASH")"
  name="$(basename "$src")"
  mkdir -p "$out"
  out="$(cd "$out" && pwd)"
  tarball="$out/$base.tar.xz"
  log "Packing $src -> $tarball"
  # The D3DMetal patterns are those of proprietary_graphics_files in scripts/lib/common.sh.
  # xz through the system tar's built-in liblzma, so neither CI nor the user's Mac needs an external compressor.
  # Level 6, xz's default: bsdtar 3.5 compresses on one thread (it ignores xz:threads), level 9 makes the pack far slower
  # for a little less download, and extraction on the user's Mac costs about the same at either level.
  COPYFILE_DISABLE=1 /usr/bin/tar -C "$(dirname "$src")" -s ",^$name,runtime," --exclude='*/lib/gptk' \
    --exclude='*[dD]3[dD][mM]etal*' --exclude='*/libd3dshared*' --exclude='.DS_Store' \
    --options xz:compression-level=6 -cJf "$tarball" "$name"
  if grep -Eiq 'd3dmetal|libd3dshared|/lib/gptk' < <(/usr/bin/tar -tf "$tarball"); then
    rm -f "$tarball"
    die "proprietary graphics files found in the pack"
  fi
  (cd "$out" && shasum -a 256 "$base.tar.xz" >"$base.tar.xz.sha256")
  write_runtime_sbom "$out" "$base"
  log "$(du -h "$tarball" | cut -f1) $tarball"
}

# fetch_runtime <hash> <dest> [from-dir]: downloads (or copies from <from-dir>), verifies and extracts into <dest>.
fetch_runtime() {
  local h="$1" dest="$2" from="${3:-}" base tmp dl
  is_hash "$h" || die "bad hash '$h'"
  base="$(base_of "$VARIANT" "$h")"
  mkdir -p "$ROOT/build"
  tmp="$(mktemp -d "${TMPDIR:-$ROOT/build}/gluon-runtime.XXXXXX")"
  dl="$tmp/dl"
  mkdir -p "$dl"
  if [[ -n "$from" ]]; then
    cp "$from/$base.tar.xz" "$from/$base.tar.xz.sha256" "$dl/"
  else
    require_tool gh
    log "Downloading $(tag_of "$VARIANT" "$h")"
    gh_ release download "$(tag_of "$VARIANT" "$h")" --dir "$dl" --pattern "$base.tar.xz" \
      --pattern "$base.tar.xz.sha256" || die_cleaning "$tmp" "download failed (does release $(tag_of "$VARIANT" "$h") exist?)"
  fi
  (cd "$dl" && shasum -a 256 -c "$base.tar.xz.sha256" >/dev/null) || die_cleaning "$tmp" "SHA-256 mismatch for $base.tar.xz"
  log "Extracting into $dest"
  mkdir -p "$tmp/x"
  /usr/bin/tar -C "$tmp/x" -xf "$dl/$base.tar.xz" || die_cleaning "$tmp" "extraction failed"
  [[ -x "$tmp/x/runtime/bin/wine" ]] || die_cleaning "$tmp" "the archive does not contain runtime/bin/wine"
  case "$dest" in
    "" | / | "$HOME") die_cleaning "$tmp" "refusing to replace '$dest'" ;;
  esac
  rm -rf "$dest"
  mkdir -p "$(dirname "$dest")"
  mv "$tmp/x/runtime" "$dest"
  rm -rf "$tmp"
}

# publish_runtime <dir>: creates the pre-release from the files pack_runtime wrote, tagged at the commit the runtime
# was built from.
publish_runtime() {
  local d="$1" base tag sha f
  require_tool gh
  load_hash
  base="$(base_of "$VARIANT" "$HASH")"
  tag="$(tag_of "$VARIANT" "$HASH")"
  for f in "$base.tar.xz" "$base.tar.xz.sha256" "$base.cdx.json"; do
    [[ -f "$d/$f" ]] || die "$d/$f missing (run pack first)"
  done
  sha="${RUNTIME_SHA:-$(git -C "$ROOT" rev-parse HEAD)}"
  log "Publishing pre-release $tag"
  delete_stale_drafts "$tag"
  # Draft first, publish after the assets are uploaded: a half-uploaded runtime is never visible to `runtime_exists`.
  if ! gh_ release create "$tag" "$d/$base.tar.xz" "$d/$base.tar.xz.sha256" "$d/$base.cdx.json" \
    --target "$sha" --draft --prerelease --latest=false \
    --title "Runtime $VARIANT $(printf '%s' "$HASH" | cut -c1-12) (internal build artifact)" \
    --notes "Gluon runtime, \`$VARIANT\` variant (\`scripts/build.sh --variant=$VARIANT\`, staged, signed and notarized), content-addressed by \`scripts/runtime-hash.sh --variant=$VARIANT\`.

Input hash: \`$HASH\`
Built from commit: \`$sha\`

Gluon.app downloads it through the runtime catalog (release \`runtime-catalog\`). It is not a Gluon release and not meant to be installed by hand: download the Gluon DMG from the latest regular release instead. Contents: \`$base.tar.xz\` (+ \`.sha256\`) and a CycloneDX SBOM (\`$base.cdx.json\`)."; then
    # Another run may have published the same runtime meanwhile (same hash, same content): that is fine.
    if runtime_exists "$HASH"; then
      log "$tag was published concurrently; nothing to do"
      return 0
    fi
    die "could not create release $tag"
  fi
  if ! gh_ release edit "$tag" --draft=false --prerelease --latest=false >/dev/null; then
    # A concurrent run may have published the same runtime first (its own draft is then left for delete_stale_drafts).
    if runtime_exists "$HASH"; then
      log "$tag was published concurrently; nothing to do"
      return 0
    fi
    die "could not publish release $tag"
  fi
}

# ensure_runtime: dist/runtimes/<variant> at the current hash, fetched when it is released and built otherwise.
ensure_runtime() {
  load_hash
  if runtime_exists "$HASH"; then
    log "Runtime $(tag_of "$VARIANT" "$HASH") is released"
    fetch_runtime "$HASH" "$DIST"
  else
    log "Runtime $(tag_of "$VARIANT" "$HASH") is not released: building it"
    "$ROOT/scripts/build.sh" --variant="$VARIANT"
  fi
}

# runtime_entry <variant> <hash> <runtime format> <repository> [from-dir]: the runtimes.json entry of one released
# runtime.
runtime_entry() {
  local variant="$1" h="$2" format="$3" repo="$4" from="${5:-}" base tag sha size
  is_hash "$h" || die "bad hash '$h' for $variant"
  base="$(base_of "$variant" "$h")"
  tag="$(tag_of "$variant" "$h")"
  if [[ -n "$from" ]]; then
    sha="$(cut -d' ' -f1 <"$from/$base.tar.xz.sha256")"
    size="$(stat -f %z "$from/$base.tar.xz")"
  else
    sha="$(gh_ release download "$tag" --pattern "$base.tar.xz.sha256" --output - | cut -d' ' -f1)" ||
      die "release $tag has no $base.tar.xz.sha256"
    size="$(gh_ release view "$tag" --json assets --jq ".assets[] | select(.name == \"$base.tar.xz\") | .size")"
  fi
  is_hash "$sha" || die "no SHA-256 for $base.tar.xz"
  [[ "$size" =~ ^[0-9]+$ ]] || die "no size for $base.tar.xz"
  jq -n --arg v "$variant" --arg h "$h" --arg sha "$sha" --argjson size "$size" --argjson format "$format" \
    --arg url "https://github.com/$repo/releases/download/$tag/$base.tar.xz" \
    '{ ($v): { hash: $h, url: $url, sha256: $sha, size: $size, runtimeFormat: $format } }'
}

# CATALOG_FORMAT: the format of runtimes.json itself, which Gluon.app reads (RuntimeCatalog.supportedFormat).
readonly CATALOG_FORMAT=2

# write_runtimes_json --runtime-format N --sequence N <variant>=<hash>... [--from-dir DIR]: the runtime catalog's
# runtimes.json. The sequence must only grow from one published catalog to the next (Gluon.app refuses a lower one).
write_runtimes_json() {
  local from="" format="" sequence="" repo arg
  local usage_line="usage: runtimes-json --runtime-format N --sequence N <variant>=<hash>... [--from-dir DIR]"
  local -a pairs=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --from-dir) from="$(absolute_path "$2" "$PWD")"; shift ;;
      --runtime-format) format="${2:-}"; shift ;;
      --sequence) sequence="${2:-}"; shift ;;
      *=*) pairs+=("$1") ;;
      *) die "$usage_line" ;;
    esac
    shift
  done
  [[ ${#pairs[@]} -gt 0 && "$format" =~ ^[1-9][0-9]*$ && "$sequence" =~ ^[1-9][0-9]*$ ]] || die "$usage_line"
  require_tool jq
  repo="$(repository)"
  for arg in "${pairs[@]}"; do
    runtime_components "${arg%%=*}" >/dev/null
    runtime_entry "${arg%%=*}" "${arg#*=}" "$format" "$repo" "$from"
  done | jq -s --argjson f "$CATALOG_FORMAT" --argjson s "$sequence" '{ format: $f, sequence: $s, runtimes: add }'
}

cmd_exists() {
  if [[ $# -ge 1 ]]; then HASH="$1"; fi
  load_hash
  runtime_exists "$HASH"
}

cmd_pack() {
  [[ $# -ge 1 ]] || die "usage: pack <out-dir> [--src DIR]"
  local out="$1" src=""
  shift
  [[ "${1:-}" != "--src" ]] || src="${2:-}"
  pack_runtime "$out" "$src"
}

cmd_fetch() {
  [[ $# -ge 1 ]] || die "usage: fetch <hash> [<dest>] [--from-dir DIR]"
  local h="$1" dest="$DIST" from=""
  shift
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --from-dir) from="${2:-}"; shift ;;
      *) dest="$(absolute_path "$1" "$PWD")" ;;
    esac
    shift
  done
  fetch_runtime "$h" "$dest" "$from"
}

main() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --variant=*) use_variant "${1#--variant=}" ;;
      --variant) use_variant "${2:-}"; shift ;;
      *) break ;;
    esac
    shift
  done
  local cmd="${1:-}"
  [[ $# -eq 0 ]] || shift
  case "$cmd" in
    hash) "$ROOT/scripts/runtime-hash.sh" --variant="$VARIANT" ;;
    exists) cmd_exists "$@" ;;
    pack) cmd_pack "$@" ;;
    fetch) cmd_fetch "$@" ;;
    publish) [[ $# -eq 1 ]] || die "usage: publish <dir>"; publish_runtime "$1" ;;
    ensure) [[ $# -eq 0 ]] || die "usage: ensure"; ensure_runtime ;;
    runtimes-json) write_runtimes_json "$@" ;;
    *) usage; exit 2 ;;
  esac
}

main "$@"
