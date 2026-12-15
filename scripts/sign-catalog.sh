#!/bin/bash
# Signs the runtime catalog that Gluon.app trusts (ADR 0057): a detached, base64 Ed25519 signature over the exact bytes
# of runtimes.json, written next to it as runtimes.json.sig. The work is done by scripts/lib/catalog-signing.swift
# through `swift`, so nothing is installed. The app checks the signature with the public key embedded in it
# (CatalogPublicKey.embedded in components/app).
#
# Usage: scripts/sign-catalog.sh sign <runtimes.json>
#        scripts/sign-catalog.sh verify <runtimes.json> [<base64 public key>]
#        scripts/sign-catalog.sh keygen <seed file>
# Environment: GLUON_CATALOG_SIGNING_KEY (sign): the private key, base64 of a raw 32-byte Ed25519 seed.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# shellcheck disable=SC2034 # read by die() in lib/common.sh
DIE_PREFIX="sign-catalog.sh"

readonly SIGNER="$ROOT/scripts/lib/catalog-signing.swift"
readonly APP_KEY_SOURCE="$ROOT/components/app/Sources/GluonCore/Domain/CatalogPublicKey.swift"

usage() {
  comment_block <<'EOF2'
Signs the runtime catalog that Gluon.app trusts (ADR 0057): a detached, base64 Ed25519 signature over the exact bytes
of runtimes.json, written next to it as runtimes.json.sig. The work is done by scripts/lib/catalog-signing.swift
through `swift`, so nothing is installed. The app checks the signature with the public key embedded in it
(CatalogPublicKey.embedded in components/app).

Usage:
  scripts/sign-catalog.sh sign <runtimes.json>    write <runtimes.json>.sig with GLUON_CATALOG_SIGNING_KEY
  scripts/sign-catalog.sh verify <runtimes.json> [<base64 public key>]
                                                  exit 0 when <runtimes.json>.sig matches the public key, by default
                                                  the one the app embeds
  scripts/sign-catalog.sh keygen <seed file>      create a new key pair: the private seed goes into <seed file> (mode
                                                  600, which must not exist), the public key to stdout. For the
                                                  maintainer, not CI (docs/RELEASING.md)
Environment: GLUON_CATALOG_SIGNING_KEY (sign): the private key, base64 of a raw 32-byte Ed25519 seed.
EOF2
}

# signer <arguments...>: runs the Swift signer.
signer() {
  require_tool swift
  swift "$SIGNER" "$@"
}

sign_catalog() {
  local file="$1" signature
  [[ -f "$file" ]] || die "$file not found"
  [[ -n "${GLUON_CATALOG_SIGNING_KEY:-}" ]] || die "GLUON_CATALOG_SIGNING_KEY is required"
  signature="$(signer sign "$file")"
  printf '%s\n' "$signature" >"$file.sig"
  log "Signed $file -> $file.sig"
}

# app_key: the public key Gluon.app embeds, read from its one definition.
app_key() {
  sed -n 's/^ *public static let embedded = "\([^"]*\)"$/\1/p' "$APP_KEY_SOURCE"
}

verify_catalog() {
  local file="$1" key="${2:-}"
  [[ -f "$file" && -f "$file.sig" ]] || die "$file and $file.sig are required"
  [[ -n "$key" ]] || key="$(app_key)"
  [[ -n "$key" ]] || die "no public key given, and $APP_KEY_SOURCE embeds none"
  signer verify "$file" "$file.sig" "$key"
}

keygen() {
  local seed="$1"
  [[ ! -e "$seed" ]] || die "$seed exists; refusing to replace a key"
  signer keygen "$seed"
}

main() {
  local cmd="${1:-}"
  [[ $# -eq 0 ]] || shift
  case "$cmd" in
    -h | --help) usage ;;
    sign) [[ $# -eq 1 ]] || bad_usage "sign needs <runtimes.json>"; sign_catalog "$1" ;;
    verify) [[ $# -ge 1 && $# -le 2 ]] || bad_usage "verify needs <runtimes.json> [<base64 public key>]"
      verify_catalog "$@" ;;
    keygen) [[ $# -eq 1 ]] || bad_usage "keygen needs <seed file>"; keygen "$1" ;;
    *) usage; exit 2 ;;
  esac
}

main "$@"
