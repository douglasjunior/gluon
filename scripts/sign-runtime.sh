#!/bin/bash
# Signs a staged runtime with the Developer ID identity and notarizes it, before scripts/runtime-artifact.sh packs it
# (ADR 0023, ADR 0057). Every Mach-O outside an app bundle is signed with the hardened runtime, a secure timestamp and
# components/app/Runtime.entitlements; then the arm64 variant's wine.app is signed as a bundle with its own
# entitlements and its provisioning profile. wine.app comes last so no other signature replaces its entitlements.
#
# Usage: ./scripts/sign-runtime.sh <runtime dir> [--no-notarize] [--help]
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# shellcheck disable=SC2034 # read by die() in lib/common.sh
DIE_PREFIX="sign-runtime.sh"
readonly ENTITLEMENTS="$ROOT/components/app/Runtime.entitlements"

RUNTIME=""
NOTARIZE=1
IDENTITY=""

usage() {
  comment_block <<'EOF'
Signs a staged runtime with the Developer ID identity and notarizes it, before scripts/runtime-artifact.sh packs it
(ADR 0023, ADR 0057). Every Mach-O outside an app bundle is signed with the hardened runtime, a secure timestamp and
components/app/Runtime.entitlements; then the arm64 variant's wine.app is signed as a bundle with its own
entitlements and its provisioning profile. wine.app comes last so no other signature replaces its entitlements.

Usage: ./scripts/sign-runtime.sh <runtime dir> [--no-notarize] [--help]
  --no-notarize  sign only

Environment:
  GLUON_SIGN_IDENTITY or APPLE_TEAM_ID                    the Developer ID Application identity (required)
  GLUON_PROVISIONING_PROFILE                              the profile of io.github.douglasjunior.gluon.wine (arm64)
  APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD, APPLE_TEAM_ID    notarization; without them the runtime is only signed
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -h | --help) usage; exit 0 ;;
      --no-notarize) NOTARIZE=0 ;;
      -*) unknown_argument "$1" ;;
      *) [[ -z "$RUNTIME" ]] || bad_usage "one runtime directory only"; RUNTIME="$(absolute_path "$1" "$PWD")" ;;
    esac
    shift
  done
  [[ -n "$RUNTIME" ]] || bad_usage "usage: scripts/sign-runtime.sh <runtime dir> [--no-notarize]"
}

check_inputs() {
  [[ -x "$RUNTIME/bin/wine" ]] || die "$RUNTIME is not a runtime (no bin/wine)"
  use_variant "$(cat "$RUNTIME/share/gluon/variant" 2>/dev/null || true)"
  IDENTITY="$(codesign_identity)"
  [[ -n "$IDENTITY" ]] || die "no Developer ID identity (set GLUON_SIGN_IDENTITY or APPLE_TEAM_ID)"
  if [[ "$VARIANT" == arm64 ]]; then
    [[ -f "${GLUON_PROVISIONING_PROFILE:-}" ]] || die "GLUON_PROVISIONING_PROFILE is required to sign the arm64 wine.app"
  fi
}

# is_macho_file <file>: true for Mach-O files, whatever their mode or extension.
is_macho_file() { grep -q 'Mach-O' < <(file -b "$1"); }

# Every Mach-O outside an app bundle: notarization rejects anything unsigned or without the hardened runtime and a
# timestamp, so a failure here fails the run.
sign_macho_files() {
  local f count=0
  log "Signing the $VARIANT runtime with the Developer ID identity"
  while IFS= read -r -d '' f; do
    is_macho_file "$f" || continue
    codesign --force --timestamp --options runtime --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$f" \
      >/dev/null || die "could not sign $f"
    count=$((count + 1))
  done < <(find "$RUNTIME" -type f -not -path '*.app/*' -print0)
  log "$count Mach-O files signed"
}

sign_bundles() {
  [[ "$VARIANT" == arm64 ]] || return 0
  log "Signing wine.app ($WINE_APP_BUNDLE_ID) with its entitlements and provisioning profile"
  sign_wine_app "$RUNTIME/lib/wine/aarch64-unix/wine.app" "$IDENTITY" "$GLUON_PROVISIONING_PROFILE"
}

verify_signatures() {
  local target
  for target in "$RUNTIME/bin/wine" "$RUNTIME/bin/wineserver"; do
    codesign --verify --strict "$target" || die "$target does not verify"
  done
  if [[ "$VARIANT" == arm64 ]]; then
    codesign --verify --strict --deep "$RUNTIME/lib/wine/aarch64-unix/wine.app" || die "wine.app does not verify"
  fi
}

# The notary service takes a zip of the tree; the runtime is not a bundle, so there is no ticket to staple and
# Gatekeeper looks the signatures up online.
notarize_runtime() {
  local zip="$ROOT/build/runtime-notarize-$VARIANT.zip"
  if [[ "$NOTARIZE" == 0 ]]; then return 0; fi
  if ! notarization_configured; then
    warn "APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD and APPLE_TEAM_ID are not all set: the runtime is signed, not notarized"
    return 0
  fi
  log "Notarizing the $VARIANT runtime (this can take several minutes)"
  mkdir -p "$LOGS_DIR"
  rm -f "$zip"
  ditto -c -k --keepParent "$RUNTIME" "$zip"
  notarize_file "$zip" "$LOGS_DIR/notarytool-runtime-$VARIANT.json"
  rm -f "$zip"
}

main() {
  parse_args "$@"
  check_inputs
  sign_macho_files
  sign_bundles
  verify_signatures
  notarize_runtime
  log "Done: $RUNTIME"
}

main "$@"
