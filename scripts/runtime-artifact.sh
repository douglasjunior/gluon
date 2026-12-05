#!/bin/bash
# Prebuilt runtime artifact: dist/gluon (the slow, Swift-independent output of scripts/build.sh), content-addressed by
# scripts/runtime-hash.sh and stored as a GitHub pre-release tagged runtime-<first 12 hex of the hash>.
#
# Usage: scripts/runtime-artifact.sh hash|exists|pack|fetch|publish|ensure ... (run without arguments for the commands)
# Environment: GH_TOKEN (gh), GITHUB_REPOSITORY (default: from the git remote), RUNTIME_HASH (override the hash),
#              RUNTIME_SHA (commit the tag points to; default HEAD).
# The pack never contains the user's GPTK / D3DMetal (lib/gptk and anything named d3dmetal are excluded).
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

DIE_PREFIX="runtime-artifact.sh"
LOG_TO_STDERR=1

# Names of the SBOM components that go into the runtime (same set as scripts/runtime-hash.sh).
readonly RUNTIME_COMPONENTS=(wine-cx dxmt dxvk vkd3d-proton nettle gnutls notproton dobby)

HASH="${RUNTIME_HASH:-}"

usage() {
  comment_block <<'EOF'
Prebuilt runtime artifact: dist/gluon (the slow, Swift-independent output of scripts/build.sh), content-addressed by
scripts/runtime-hash.sh and stored as a GitHub pre-release tagged runtime-<first 12 hex of the hash>.

Usage:
  scripts/runtime-artifact.sh hash                         print the input hash
  scripts/runtime-artifact.sh exists [<hash>]              exit 0 if the runtime release exists (with its assets)
  scripts/runtime-artifact.sh pack <out-dir> [--src DIR]   gluon-runtime-<hash>.tar.zst + .sha256 + .cdx.json
  scripts/runtime-artifact.sh fetch <hash> <dest> [--from-dir DIR]
                                                           download + verify + extract into <dest> (e.g. dist/gluon);
                                                           --from-dir uses local files instead of gh (testing)
  scripts/runtime-artifact.sh publish <dir>                create the pre-release from the files `pack` wrote
  scripts/runtime-artifact.sh ensure [--no-fetch]          release exists: fetch it into dist/gluon; otherwise build.sh,
                                                           pack and publish it (dist/gluon is then the fresh build).
                                                           --no-fetch: only make sure the release exists (runtime.yml)
Environment: GH_TOKEN (gh), GITHUB_REPOSITORY (default: from the git remote), RUNTIME_HASH (override the hash),
             RUNTIME_SHA (commit the tag points to; default HEAD).
The pack never contains the user's GPTK / D3DMetal (lib/gptk and anything named d3dmetal are excluded).
EOF
  # The help has always ended with this line (the old `sed -n 2,19p` range included it); kept so the output is unchanged.
  echo "set -euo pipefail"
}

# gh_ <gh arguments...>: gh, targeting $GITHUB_REPOSITORY when it is set.
gh_() {
  if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
    gh "$@" -R "$GITHUB_REPOSITORY"
  else
    gh "$@"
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
is_hash() { printf '%s' "$1" | grep -Eq '^[0-9a-f]{64}$'; }

# load_hash: sets HASH (RUNTIME_HASH or scripts/runtime-hash.sh) and validates it.
load_hash() {
  [[ -n "$HASH" ]] || HASH="$("$ROOT/scripts/runtime-hash.sh")"
  is_hash "$HASH" || die "bad hash '$HASH'"
}

tag_of() { printf 'runtime-%s' "$(printf '%s' "$1" | cut -c1-12)"; }
base_of() { printf 'gluon-runtime-%s' "$1"; }

# runtime_exists <hash>: 0 when the release has both the tarball and its checksum.
runtime_exists() {
  local h="$1" assets
  assets="$(gh_ release view "$(tag_of "$h")" --json assets --jq '.assets[].name' 2>/dev/null)" || return 1
  printf '%s\n' "$assets" | grep -qx "$(base_of "$h").tar.zst" && printf '%s\n' "$assets" | grep -qx "$(base_of "$h").tar.zst.sha256"
}

# write_runtime_sbom <out dir> <base name>: CycloneDX SBOM of the runtime, i.e. the components that went into it plus
# the input hash.
write_runtime_sbom() {
  local out="$1" base="$2"
  jq --arg h "$HASH" --arg v "$(printf '%s' "$HASH" | cut -c1-12)" --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg sha "$(cut -d' ' -f1 <"$out/$base.tar.zst.sha256")" --arg fmt "$(grep -m1 '^RUNTIME_FORMAT=' "$ROOT/scripts/runtime-hash.sh" | cut -d= -f2)" \
    --argjson names "$(printf '%s\n' "${RUNTIME_COMPONENTS[@]}" | jq -R . | jq -s .)" '
    { bomFormat: "CycloneDX", specVersion: "1.6", version: 1,
      metadata: { timestamp: $t,
        component: { type: "application", "bom-ref": "gluon-runtime", name: "gluon-runtime", version: $v,
          description: "Prebuilt Gluon runtime (dist/gluon of scripts/build.sh, Wine CX variant)",
          hashes: [ { alg: "SHA-256", content: $sha } ],
          properties: [ { name: "gluon:runtime-input-hash", value: $h }, { name: "gluon:runtime-format", value: $fmt } ] } },
      components: [ .components[] | select(.name as $n | $names | index($n)) ] }' "$ROOT/sbom.cdx.json" >"$out/$base.cdx.json"
}

# pack_runtime <out dir> [src]
pack_runtime() {
  local out="$1" src="${2:-$ROOT/dist/gluon}" base tarball
  require_tool zstd
  require_tool jq
  [[ -x "$src/bin/wine" ]] || die "$src is not a built Gluon tree (no bin/wine); run scripts/build.sh"
  [[ "$(basename "$src")" == gluon ]] || die "source directory must be named 'gluon' (got $(basename "$src"))"
  load_hash
  base="$(base_of "$HASH")"
  mkdir -p "$out"
  out="$(cd "$out" && pwd)"
  tarball="$out/$base.tar.zst"
  log "Packing $src -> $tarball"
  # Top-level directory is always "gluon". lib/gptk is the user's own GPTK (never redistributed). The Swift launcher
  # (gluon, scripts/steam-compat-map) is not part of the runtime hash, so it is not packed either.
  COPYFILE_DISABLE=1 tar -C "$(dirname "$src")" --exclude='gluon/lib/gptk' --exclude='*[dD]3[dD][mM]etal*' \
    --exclude='*/libd3dshared*' --exclude='.DS_Store' --exclude='gluon/gluon' --exclude='gluon/scripts' \
    -cf - gluon | zstd -q -T0 -10 -f -o "$tarball"
  if tar -tf "$tarball" | grep -Eiq 'd3dmetal|libd3dshared|/lib/gptk'; then
    rm -f "$tarball"
    die "proprietary graphics files found in the pack"
  fi
  (cd "$out" && shasum -a 256 "$base.tar.zst" >"$base.tar.zst.sha256")
  write_runtime_sbom "$out" "$base"
  log "$(du -h "$tarball" | cut -f1) $tarball"
}

# fetch_runtime <hash> <dest> [from-dir]: downloads (or copies from <from-dir>), verifies and extracts into <dest>.
fetch_runtime() {
  local h="$1" dest="$2" from="${3:-}" base tmp dl
  require_tool zstd
  is_hash "$h" || die "bad hash '$h'"
  base="$(base_of "$h")"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/gluon-runtime.XXXXXX")"
  dl="$tmp/dl"
  mkdir -p "$dl"
  if [[ -n "$from" ]]; then
    cp "$from/$base.tar.zst" "$from/$base.tar.zst.sha256" "$dl/"
  else
    require_tool gh
    log "Downloading $(tag_of "$h")"
    gh_ release download "$(tag_of "$h")" --dir "$dl" --pattern "$base.tar.zst" --pattern "$base.tar.zst.sha256" \
      || die_cleaning "$tmp" "download failed (does release $(tag_of "$h") exist?)"
  fi
  (cd "$dl" && shasum -a 256 -c "$base.tar.zst.sha256" >/dev/null) || die_cleaning "$tmp" "SHA-256 mismatch for $base.tar.zst"
  log "Extracting into $dest"
  mkdir -p "$tmp/x"
  zstd -q -d -c "$dl/$base.tar.zst" | tar -C "$tmp/x" -xf - || die_cleaning "$tmp" "extraction failed"
  [[ -x "$tmp/x/gluon/bin/wine" ]] || die_cleaning "$tmp" "the archive does not contain gluon/bin/wine"
  case "$dest" in
    "" | / | "$HOME") die_cleaning "$tmp" "refusing to replace '$dest'" ;;
  esac
  rm -rf "$dest"
  mkdir -p "$(dirname "$dest")"
  mv "$tmp/x/gluon" "$dest"
  rm -rf "$tmp"
}

# publish_runtime <dir>: creates the pre-release from the files pack_runtime wrote.
publish_runtime() {
  local d="$1" h base tag sha f
  require_tool gh
  load_hash
  h="$HASH"
  base="$(base_of "$h")"
  tag="$(tag_of "$h")"
  for f in "$base.tar.zst" "$base.tar.zst.sha256" "$base.cdx.json"; do
    [[ -f "$d/$f" ]] || die "$d/$f missing (run pack first)"
  done
  sha="${RUNTIME_SHA:-$(git -C "$ROOT" rev-parse HEAD)}"
  # No --target: the tag goes on the default branch tip. GitHub rejects GITHUB_TOKEN releases whose target commit
  # differs from the default branch in .github/workflows/ (403 "Resource not accessible by integration"), which
  # happens whenever main moves on during the ~45 min build. The build commit is recorded in the notes and SBOM.
  log "Publishing pre-release $tag"
  # Draft first, publish after the assets are uploaded: a half-uploaded runtime is never visible to `runtime_exists`.
  if ! gh_ release create "$tag" "$d/$base.tar.zst" "$d/$base.tar.zst.sha256" "$d/$base.cdx.json" \
    --draft --prerelease --latest=false \
    --title "Runtime $(printf '%s' "$h" | cut -c1-12) (internal build artifact)" \
    --notes "Prebuilt Gluon runtime (\`dist/gluon\` from \`scripts/build.sh\`), content-addressed by \`scripts/runtime-hash.sh\`.

Input hash: \`$h\`
Built from commit: \`$sha\`

This is an internal build artifact consumed by the app releases (\`.github/workflows/release.yml\`), which download it instead of recompiling Wine. It is not a Gluon release and not meant to be installed by hand: download the Gluon DMG from the latest regular release instead. Contents: \`$base.tar.zst\` (+ \`.sha256\`) and a CycloneDX SBOM (\`$base.cdx.json\`)."; then
    # Another run may have published the same runtime meanwhile (same hash, same content): that is fine.
    if runtime_exists "$h"; then
      log "$tag was published concurrently; nothing to do"
      return 0
    fi
    die "could not create release $tag"
  fi
  gh_ release edit "$tag" --draft=false --prerelease --latest=false >/dev/null
}

# ensure_runtime [--no-fetch]: fetches the runtime if it is released, otherwise builds, packs and publishes it.
ensure_runtime() {
  local nofetch=0 tmp
  [[ "${1:-}" != "--no-fetch" ]] || nofetch=1
  load_hash
  if runtime_exists "$HASH"; then
    log "Runtime $(tag_of "$HASH") already exists"
    [[ "$nofetch" == 1 ]] || fetch_runtime "$HASH" "$ROOT/dist/gluon"
    return 0
  fi
  log "Runtime $(tag_of "$HASH") not found: building it"
  "$ROOT/scripts/build.sh"
  tmp="$ROOT/build/runtime-pack"
  rm -rf "$tmp"
  pack_runtime "$tmp"
  publish_runtime "$tmp"
}

# Subcommand handlers: they validate the arguments, then call the functions above.
cmd_exists() {
  if [[ $# -ge 1 ]]; then HASH="$1"; fi
  load_hash
  runtime_exists "$HASH"
}

cmd_pack() {
  [[ $# -ge 1 ]] || die "usage: pack <out-dir> [--src DIR]"
  local out="$1" src=""
  shift
  [[ "${1:-}" != "--src" ]] || src="$2"
  pack_runtime "$out" "$src"
}

cmd_fetch() {
  [[ $# -ge 2 ]] || die "usage: fetch <hash> <dest> [--from-dir DIR]"
  local from="${3:-}"
  [[ "$from" != "--from-dir" ]] || from="${4:-}"
  fetch_runtime "$1" "$2" "$from"
}

main() {
  local cmd="${1:-}"
  [[ $# -eq 0 ]] || shift
  case "$cmd" in
    hash) "$ROOT/scripts/runtime-hash.sh" ;;
    exists) cmd_exists "$@" ;;
    pack) cmd_pack "$@" ;;
    fetch) cmd_fetch "$@" ;;
    publish) [[ $# -eq 1 ]] || die "usage: publish <dir>"; publish_runtime "$1" ;;
    ensure) ensure_runtime "${1:-}" ;;
    *) usage; exit 2 ;;
  esac
}

main "$@"
