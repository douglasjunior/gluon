#!/bin/bash
# Prebuilt runtime artifact: dist/gluon (the slow, Swift-independent output of scripts/build.sh), content-addressed by
# scripts/runtime-hash.sh and stored as a GitHub pre-release tagged runtime-<first 12 hex of the hash>.
#
# Usage:
#   scripts/runtime-artifact.sh hash                         print the input hash
#   scripts/runtime-artifact.sh exists [<hash>]              exit 0 if the runtime release exists (with its assets)
#   scripts/runtime-artifact.sh pack <out-dir> [--src DIR]   gluon-runtime-<hash>.tar.zst + .sha256 + .cdx.json
#   scripts/runtime-artifact.sh fetch <hash> <dest> [--from-dir DIR]
#                                                            download + verify + extract into <dest> (e.g. dist/gluon);
#                                                            --from-dir uses local files instead of gh (testing)
#   scripts/runtime-artifact.sh publish <dir>                create the pre-release from the files `pack` wrote
#   scripts/runtime-artifact.sh ensure [--no-fetch]          release exists: fetch it into dist/gluon; otherwise build.sh,
#                                                            pack and publish it (dist/gluon is then the fresh build).
#                                                            --no-fetch: only make sure the release exists (runtime.yml)
# Environment: GH_TOKEN (gh), GITHUB_REPOSITORY (default: from the git remote), RUNTIME_HASH (override the hash),
#              RUNTIME_SHA (commit the tag points to; default HEAD).
# The pack never contains the user's GPTK / D3DMetal (lib/gptk and anything named d3dmetal are excluded).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
log() { echo "==> $*" >&2; }
die() { echo "runtime-artifact.sh: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "$1 is required"; }
repo_args() { [ -z "${GITHUB_REPOSITORY:-}" ] || printf -- '-R\n%s\n' "$GITHUB_REPOSITORY"; }
gh_() { local a=(); while IFS= read -r l; do a+=("$l"); done <<EOF2
$(repo_args)
EOF2
  gh "$@" ${a[@]+"${a[@]}"}; }

HASH="${RUNTIME_HASH:-}"
get_hash() { [ -n "$HASH" ] || HASH="$("$ROOT/scripts/runtime-hash.sh")"; printf '%s' "$HASH" | grep -Eq '^[0-9a-f]{64}$' || die "bad hash '$HASH'"; }
tag_of() { printf 'runtime-%s' "$(printf '%s' "$1" | cut -c1-12)"; }
base_of() { printf 'gluon-runtime-%s' "$1"; }

exists() { # hash -> 0 when the release has both the tarball and its checksum
  local h="$1" assets
  assets="$(gh_ release view "$(tag_of "$h")" --json assets --jq '.assets[].name' 2>/dev/null)" || return 1
  printf '%s\n' "$assets" | grep -qx "$(base_of "$h").tar.zst" && printf '%s\n' "$assets" | grep -qx "$(base_of "$h").tar.zst.sha256"
}

pack() { # out-dir [src]
  local out="$1" src="${2:-$ROOT/dist/gluon}" base tar sum
  need zstd; need jq
  [ -x "$src/bin/wine" ] || die "$src is not a built Gluon tree (no bin/wine); run scripts/build.sh"
  [ "$(basename "$src")" = gluon ] || die "source directory must be named 'gluon' (got $(basename "$src"))"
  get_hash; base="$(base_of "$HASH")"
  mkdir -p "$out"; out="$(cd "$out" && pwd)"; tar="$out/$base.tar.zst"
  log "Packing $src -> $tar"
  # Top-level directory is always "gluon". lib/gptk is the user's own GPTK (never redistributed). The Swift launcher
  # (gluon, scripts/steam-compat-map) is not part of the runtime hash, so it is not packed either.
  COPYFILE_DISABLE=1 tar -C "$(dirname "$src")" --exclude='gluon/lib/gptk' --exclude='*[dD]3[dD][mM]etal*' \
    --exclude='*/libd3dshared*' --exclude='.DS_Store' --exclude='gluon/gluon' --exclude='gluon/scripts' \
    -cf - gluon | zstd -q -T0 -10 -f -o "$tar"
  if tar -tf "$tar" | grep -Eiq 'd3dmetal|libd3dshared|/lib/gptk'; then rm -f "$tar"; die "proprietary graphics files found in the pack"; fi
  ( cd "$out" && shasum -a 256 "$base.tar.zst" >"$base.tar.zst.sha256" )
  # CycloneDX SBOM of the runtime: the components that went into it, plus the input hash.
  jq --arg h "$HASH" --arg v "$(printf '%s' "$HASH" | cut -c1-12)" --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
     --arg sha "$(cut -d' ' -f1 <"$out/$base.tar.zst.sha256")" --arg fmt "$(grep -m1 '^RUNTIME_FORMAT=' "$ROOT/scripts/runtime-hash.sh" | cut -d= -f2)" \
     --argjson names "$(printf '%s\n' wine-cx dxmt dxvk vkd3d-proton nettle gnutls notproton dobby | jq -R . | jq -s .)" '
    { bomFormat: "CycloneDX", specVersion: "1.6", version: 1,
      metadata: { timestamp: $t,
        component: { type: "application", "bom-ref": "gluon-runtime", name: "gluon-runtime", version: $v,
          description: "Prebuilt Gluon runtime (dist/gluon of scripts/build.sh, Wine CX variant)",
          hashes: [ { alg: "SHA-256", content: $sha } ],
          properties: [ { name: "gluon:runtime-input-hash", value: $h }, { name: "gluon:runtime-format", value: $fmt } ] } },
      components: [ .components[] | select(.name as $n | $names | index($n)) ] }' "$ROOT/sbom.cdx.json" >"$out/$base.cdx.json"
  log "$(du -h "$tar" | cut -f1) $tar"
}

fetch() { # hash dest [from-dir]
  local h="$1" dest="$2" from="${3:-}" base tmp dl
  need zstd
  printf '%s' "$h" | grep -Eq '^[0-9a-f]{64}$' || die "bad hash '$h'"
  base="$(base_of "$h")"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/gluon-runtime.XXXXXX")"; dl="$tmp/dl"; mkdir -p "$dl"
  if [ -n "$from" ]; then
    cp "$from/$base.tar.zst" "$from/$base.tar.zst.sha256" "$dl/"
  else
    need gh
    log "Downloading $(tag_of "$h")"
    gh_ release download "$(tag_of "$h")" --dir "$dl" --pattern "$base.tar.zst" --pattern "$base.tar.zst.sha256" || { rm -rf "$tmp"; die "download failed (does release $(tag_of "$h") exist?)"; }
  fi
  ( cd "$dl" && shasum -a 256 -c "$base.tar.zst.sha256" >/dev/null ) || { rm -rf "$tmp"; die "SHA-256 mismatch for $base.tar.zst"; }
  log "Extracting into $dest"
  mkdir -p "$tmp/x"
  zstd -q -d -c "$dl/$base.tar.zst" | tar -C "$tmp/x" -xf - || { rm -rf "$tmp"; die "extraction failed"; }
  [ -x "$tmp/x/gluon/bin/wine" ] || { rm -rf "$tmp"; die "the archive does not contain gluon/bin/wine"; }
  case "$dest" in ""|/|"$HOME") rm -rf "$tmp"; die "refusing to replace '$dest'" ;; esac
  rm -rf "$dest"; mkdir -p "$(dirname "$dest")"
  mv "$tmp/x/gluon" "$dest"; rm -rf "$tmp"
}

publish() { # dir
  local d="$1" h base tag sha
  need gh; get_hash; h="$HASH"; base="$(base_of "$h")"; tag="$(tag_of "$h")"
  for f in "$base.tar.zst" "$base.tar.zst.sha256" "$base.cdx.json"; do [ -f "$d/$f" ] || die "$d/$f missing (run pack first)"; done
  sha="${RUNTIME_SHA:-$(git -C "$ROOT" rev-parse HEAD)}"
  # No --target: the tag goes on the default branch tip. GitHub rejects GITHUB_TOKEN releases whose target commit
  # differs from the default branch in .github/workflows/ (403 "Resource not accessible by integration"), which
  # happens whenever main moves on during the ~45 min build. The build commit is recorded in the notes and SBOM.
  log "Publishing pre-release $tag"
  # Draft first, publish after the assets are uploaded: a half-uploaded runtime is never visible to `exists`.
  if ! gh_ release create "$tag" "$d/$base.tar.zst" "$d/$base.tar.zst.sha256" "$d/$base.cdx.json" \
      --draft --prerelease --latest=false \
      --title "Runtime $(printf '%s' "$h" | cut -c1-12) (internal build artifact)" \
      --notes "Prebuilt Gluon runtime (\`dist/gluon\` from \`scripts/build.sh\`), content-addressed by \`scripts/runtime-hash.sh\`.

Input hash: \`$h\`
Built from commit: \`$sha\`

This is an internal build artifact consumed by the app releases (\`.github/workflows/release.yml\`), which download it instead of recompiling Wine. It is not a Gluon release and not meant to be installed by hand: download the Gluon DMG from the latest regular release instead. Contents: \`$base.tar.zst\` (+ \`.sha256\`) and a CycloneDX SBOM (\`$base.cdx.json\`)."; then
    # Another run may have published the same runtime meanwhile (same hash, same content): that is fine.
    exists "$h" && { log "$tag was published concurrently; nothing to do"; return 0; }
    die "could not create release $tag"
  fi
  gh_ release edit "$tag" --draft=false --prerelease --latest=false >/dev/null
}

ensure() { # [--no-fetch]
  local nofetch=0 tmp
  [ "${1:-}" != "--no-fetch" ] || nofetch=1
  get_hash
  if exists "$HASH"; then
    log "Runtime $(tag_of "$HASH") already exists"
    [ "$nofetch" = 1 ] || fetch "$HASH" "$ROOT/dist/gluon"
    return 0
  fi
  log "Runtime $(tag_of "$HASH") not found: building it"
  "$ROOT/scripts/build.sh"
  tmp="$ROOT/build/runtime-pack"; rm -rf "$tmp"
  pack "$tmp"
  publish "$tmp"
}

cmd="${1:-}"; [ $# -eq 0 ] || shift
case "$cmd" in
  hash)    "$ROOT/scripts/runtime-hash.sh" ;;
  exists)  [ $# -ge 1 ] && HASH="$1"; get_hash; exists "$HASH" ;;
  pack)    [ $# -ge 1 ] || die "usage: pack <out-dir> [--src DIR]"
           out="$1"; shift; src=""; [ "${1:-}" != "--src" ] || src="$2"
           pack "$out" ${src:+"$src"} ;;
  fetch)   [ $# -ge 2 ] || die "usage: fetch <hash> <dest> [--from-dir DIR]"
           [ "${3:-}" != "--from-dir" ] || set -- "$1" "$2" "${4:-}"
           fetch "$1" "$2" "${3:-}" ;;
  publish) [ $# -eq 1 ] || die "usage: publish <dir>"; publish "$1" ;;
  ensure)  ensure "${1:-}" ;;
  *) sed -n '2,19p' "$0"; exit 2 ;;
esac
