#!/bin/bash
# Signing material for the GitHub workflows (runtime.yml, release.yml), from repository secrets passed in the
# environment of the step that runs it. Nothing secret is printed.
#
# Usage: scripts/ci-signing.sh import-certificate|import-profile|cleanup
#   import-certificate  CSC_LINK (base64 of the Developer ID Application .p12) and CSC_KEY_PASSWORD go into a temporary
#                       keychain, which becomes the user's search list
#   import-profile      GLUON_PROVISIONING_PROFILE_BASE64 is decoded into $RUNNER_TEMP, and GLUON_PROVISIONING_PROFILE
#                       pointing to it is added to $GITHUB_ENV for the later steps
#   cleanup             deletes the temporary keychain and the profile
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

# shellcheck disable=SC2034 # read by die() in lib/common.sh
DIE_PREFIX="ci-signing.sh"

usage() {
  comment_block <<'EOF'
Signing material for the GitHub workflows (runtime.yml, release.yml), from repository secrets passed in the
environment of the step that runs it. Nothing secret is printed.

Usage: scripts/ci-signing.sh import-certificate|import-profile|cleanup
  import-certificate  CSC_LINK (base64 of the Developer ID Application .p12) and CSC_KEY_PASSWORD go into a temporary
                      keychain, which becomes the user's search list
  import-profile      GLUON_PROVISIONING_PROFILE_BASE64 is decoded into $RUNNER_TEMP, and GLUON_PROVISIONING_PROFILE
                      pointing to it is added to $GITHUB_ENV for the later steps
  cleanup             deletes the temporary keychain and the profile
EOF
}

keychain() { echo "$RUNNER_TEMP/signing.keychain-db"; }
profile() { echo "$RUNNER_TEMP/gluon-wine.provisionprofile"; }

import_certificate() {
  local password p12="$RUNNER_TEMP/certificate.p12"
  [[ -n "${CSC_LINK:-}" && -n "${CSC_KEY_PASSWORD:-}" ]] || die "CSC_LINK and CSC_KEY_PASSWORD are required"
  password="$(uuidgen)"
  base64 --decode <<<"$CSC_LINK" >"$p12"
  security create-keychain -p "$password" "$(keychain)"
  security set-keychain-settings -lut 21600 "$(keychain)"
  security unlock-keychain -p "$password" "$(keychain)"
  security import "$p12" -P "$CSC_KEY_PASSWORD" -A -t cert -f pkcs12 -k "$(keychain)"
  security set-key-partition-list -S apple-tool:,apple: -k "$password" "$(keychain)" >/dev/null
  security list-keychains -d user -s "$(keychain)" login.keychain-db
  rm -f "$p12"
}

import_profile() {
  [[ -n "${GLUON_PROVISIONING_PROFILE_BASE64:-}" ]] || die "GLUON_PROVISIONING_PROFILE_BASE64 is required"
  [[ -n "${GITHUB_ENV:-}" ]] || die "GITHUB_ENV is not set (run in a GitHub workflow)"
  base64 --decode <<<"$GLUON_PROVISIONING_PROFILE_BASE64" >"$(profile)"
  security cms -D -i "$(profile)" >/dev/null || die "GLUON_PROVISIONING_PROFILE_BASE64 is not a provisioning profile"
  echo "GLUON_PROVISIONING_PROFILE=$(profile)" >>"$GITHUB_ENV"
}

cleanup() {
  security delete-keychain "$(keychain)" 2>/dev/null || true
  rm -f "$(profile)"
}

main() {
  case "${1:-}" in
    import-certificate | import-profile | cleanup) ;;
    -h | --help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
  [[ -n "${RUNNER_TEMP:-}" ]] || die "RUNNER_TEMP is not set (run in a GitHub workflow)"
  case "$1" in
    import-certificate) import_certificate ;;
    import-profile) import_profile ;;
    cleanup) cleanup ;;
  esac
}

main "$@"
