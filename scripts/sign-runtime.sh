#!/bin/bash
# Signs a staged runtime with the Developer ID identity and notarizes it, before scripts/runtime-artifact.sh packs it
# (ADR 0023, ADR 0057). Every Mach-O outside an app bundle is signed again, whatever signature it had (the build and
# the staging sign ad hoc), with the hardened runtime and a secure timestamp; the Wine loaders (bin/wine and
# lib/wine/*-unix/wine) also get components/app/Runtime.entitlements, no other file gets entitlements. Then the arm64
# variant's wine.app is signed as a bundle with its own entitlements and its provisioning profile; it comes last so no
# other signature replaces its entitlements. Finally every Mach-O is checked to carry the Developer ID signature.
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
(ADR 0023, ADR 0057). Every Mach-O outside an app bundle is signed again, whatever signature it had (the build and
the staging sign ad hoc), with the hardened runtime and a secure timestamp; the Wine loaders (bin/wine and
lib/wine/*-unix/wine) also get components/app/Runtime.entitlements, no other file gets entitlements. Then the arm64
variant's wine.app is signed as a bundle with its own entitlements and its provisioning profile; it comes last so no
other signature replaces its entitlements. Finally every Mach-O is checked to carry the Developer ID signature.

Usage: ./scripts/sign-runtime.sh <runtime dir> [--no-notarize] [--help]
  --no-notarize  sign only, for a local check; a runtime to publish is always notarized

Environment:
  GLUON_SIGN_IDENTITY or APPLE_TEAM_ID                    the Developer ID Application identity (required)
  GLUON_PROVISIONING_PROFILE                              the profile of io.github.douglasjunior.gluon.wine (arm64)
  APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD, APPLE_TEAM_ID    notarization (required unless --no-notarize)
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
  if [[ "$NOTARIZE" == 1 ]] && ! notarization_configured; then
    die "APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD and APPLE_TEAM_ID must all be set to notarize (--no-notarize signs only)"
  fi
}

# is_macho_file <file>: true for Mach-O files, whatever their mode or extension.
is_macho_file() { grep -q 'Mach-O' < <(file -b "$1"); }

# loader_executable <path relative to the runtime>: true for the executables that run Windows code, the only files that
# need Runtime.entitlements: the bin/wine entry point and the loader of lib/wine/<arch>-unix. wineserver runs no guest
# code, and a library takes the hardened-runtime state of the process that loads it.
loader_executable() {
  case "$1" in
    bin/wine | lib/wine/*-unix/wine) return 0 ;;
    *) return 1 ;;
  esac
}

# Every Mach-O outside an app bundle: notarization rejects anything unsigned or without the hardened runtime and a
# timestamp, so a failure here fails the run.
sign_macho_files() {
  local f count=0
  local -a entitlements
  log "Signing the $VARIANT runtime with the Developer ID identity"
  while IFS= read -r -d '' f; do
    is_macho_file "$f" || continue
    entitlements=()
    if loader_executable "${f#"$RUNTIME"/}"; then entitlements=(--entitlements "$ENTITLEMENTS"); fi
    codesign --force --timestamp --options runtime ${entitlements[@]+"${entitlements[@]}"} --sign "$IDENTITY" "$f" \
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

# verify_signed <path>: dies unless the file or bundle verifies and carries a Developer ID signature with the hardened
# runtime, not the ad hoc one the build and the staging leave.
verify_signed() {
  local target="$1" details
  codesign --verify --strict "$target" || die "$target does not verify"
  details="$(codesign -dv --verbose=2 "$target" 2>&1)"
  ! grep -q '^Signature=adhoc' <<<"$details" || die "$target is still signed ad hoc"
  grep -Eq '^TeamIdentifier=[A-Z0-9]{10}$' <<<"$details" || die "$target has no Team ID"
  grep -Eq '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime' <<<"$details" || die "$target lacks the hardened runtime"
}

verify_signatures() {
  local f
  log "Verifying every signature"
  while IFS= read -r -d '' f; do
    if is_macho_file "$f"; then verify_signed "$f"; fi
  done < <(find "$RUNTIME" -type f -not -path '*.app/*' -print0)
  if [[ "$VARIANT" == arm64 ]]; then
    codesign --verify --strict --deep "$RUNTIME/lib/wine/aarch64-unix/wine.app" || die "wine.app does not verify"
    verify_signed "$RUNTIME/lib/wine/aarch64-unix/wine.app"
  fi
}

# The notary service takes a zip of the tree; the runtime is not a bundle, so there is no ticket to staple and
# Gatekeeper looks the signatures up online.
notarize_runtime() {
  local zip="$ROOT/build/runtime-notarize-$VARIANT.zip"
  if [[ "$NOTARIZE" == 0 ]]; then
    warn "--no-notarize: the runtime is signed, not notarized, and must not be published"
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
