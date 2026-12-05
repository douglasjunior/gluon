#!/bin/bash
# Builds the native Swift launcher (components/launcher, release, arm64) and installs it into a runtime tree:
#   <dir>/gluon                      the Steam-facing launcher (toolmanifest.vdf: "/gluon %verb%")
#   <dir>/scripts/steam-compat-map   offline Steam config.vdf compatibility-mapping editor
#   <dir>/scripts/gluon-setup        CLI of the native setup steps (components/app, product gluon-setup; behind install-steam.sh
#                                     and import-gptk.sh, ADR 0022)
# Used by build.sh (dist/gluon, dev) and stage-runtime.sh (the app's runtime), so both have the same layout. The
# launcher and gluon-setup are deliberately not part of the prebuilt-runtime hash (scripts/runtime-hash.sh): it is always built from source here.
#
# Usage: scripts/install-launcher.sh <runtime dir>
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly LOGS="$LOGS_DIR"
readonly SETUP_SCRATCH="$ROOT/build/setup-swift"

usage() {
  comment_block <<'EOF'
Builds the native Swift launcher (components/launcher, release, arm64) and installs it into a runtime tree:
  <dir>/gluon                      the Steam-facing launcher (toolmanifest.vdf: "/gluon %verb%")
  <dir>/scripts/steam-compat-map   offline Steam config.vdf compatibility-mapping editor
  <dir>/scripts/gluon-setup        CLI of the native setup steps (components/app, product gluon-setup; behind install-steam.sh
                                    and import-gptk.sh, ADR 0022)
Used by build.sh (dist/gluon, dev) and stage-runtime.sh (the app's runtime), so both have the same layout. The
launcher and gluon-setup are deliberately not part of the prebuilt-runtime hash (scripts/runtime-hash.sh): it is always built from source here.

Usage: scripts/install-launcher.sh <runtime dir>
EOF
}

# swift_release_build <package dir> <log file> <failure message> <extra swift build args...>: release arm64 build with
# the output in the log file; on failure the end of the log is shown.
swift_release_build() {
  local package_dir="$1" logfile="$2" failure="$3"
  shift 3
  (cd "$package_dir" && swift build -c release --arch arm64 "$@" >"$logfile" 2>&1) \
    || {
      tail -n 20 "$logfile"
      die "$failure (see $logfile)"
    }
}

# swift_bin_path <package dir> <extra swift build args...>: directory holding the release products.
swift_bin_path() {
  local package_dir="$1"
  shift
  (cd "$package_dir" && swift build -c release --arch arm64 "$@" --show-bin-path)
}

install_launcher() {
  local bin
  log "Building the native launcher (components/launcher, release, arm64)"
  swift_release_build "$ROOT/components/launcher" "$LOGS/launcher-swift.log" "swift build failed"
  bin="$(swift_bin_path "$ROOT/components/launcher")"
  install -m 755 "$bin/gluon" "$OUT/gluon"
  install -m 755 "$bin/steam-compat-map" "$OUT/scripts/steam-compat-map"
}

install_gluon_setup() {
  local bin
  local setup_args=(--product gluon-setup --scratch-path "$SETUP_SCRATCH")
  log "Building gluon-setup (components/app, release, arm64)"
  swift_release_build "$ROOT/components/app" "$LOGS/gluon-setup-swift.log" "gluon-setup build failed" "${setup_args[@]}"
  bin="$(swift_bin_path "$ROOT/components/app" "${setup_args[@]}")"
  install -m 755 "$bin/gluon-setup" "$OUT/scripts/gluon-setup"
}

main() {
  case "${1:-}" in
    "" | -h | --help) usage; exit 2 ;;
  esac
  OUT="$1"
  mkdir -p "$LOGS" "$OUT/scripts"
  [[ -f "$ROOT/components/launcher/Package.swift" ]] || die "components/launcher missing"
  require_tool swift "swift not found (install the Xcode command line tools)"
  install_launcher
  install_gluon_setup
}

main "$@"
