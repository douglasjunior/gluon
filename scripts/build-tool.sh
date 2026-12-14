#!/bin/bash
# Builds Gluon's Steam compatibility tool, gluon_proton ("Gluon"), into dist/tool/. Everything in it runs on the Mac
# side and is the same for every runtime variant (ADR 0057):
#   gluon                       the Swift launcher (components/launcher, release, arm64); toolmanifest.vdf runs it
#   compatibilitytool.vdf       the tool's id and display name (manifests/)
#   toolmanifest.vdf            the command line Steam runs (manifests/)
#   lib/libgluon_enabler.dylib  the Steam enabler (components/enabler, with Dobby)
#   share/gluon/anchors/        the enabler's per-build anchor files
# Gluon.app embeds the directory as Contents/Resources/tool (components/app/build-app.sh).
#
# Usage: ./scripts/build-tool.sh [--help]
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

MIN_MACOS="$(min_macos)"
readonly MIN_MACOS
JOBS="$(cpu_count)"
readonly JOBS
# Dobby is its own submodule (third_party/dobby); its static library is built for arm64 directly.
readonly DOBBY_CMAKE_ARGS=(
  -DCMAKE_OSX_ARCHITECTURES=arm64 "-DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_MACOS" -DCMAKE_BUILD_TYPE=Release
  -DDOBBY_GENERATE_SHARED=OFF -DDOBBY_DEBUG=OFF
)

usage() {
  comment_block <<'EOF'
Builds Gluon's Steam compatibility tool, gluon_proton ("Gluon"), into dist/tool/. Everything in it runs on the Mac
side and is the same for every runtime variant (ADR 0057):
  gluon                       the Swift launcher (components/launcher, release, arm64); toolmanifest.vdf runs it
  compatibilitytool.vdf       the tool's id and display name (manifests/)
  toolmanifest.vdf            the command line Steam runs (manifests/)
  lib/libgluon_enabler.dylib  the Steam enabler (components/enabler, with Dobby)
  share/gluon/anchors/        the enabler's per-build anchor files
Gluon.app embeds the directory as Contents/Resources/tool (components/app/build-app.sh).

Usage: ./scripts/build-tool.sh [--help]
EOF
}

# The library is rebuilt when the Dobby commit or the CMake arguments change. Only libdobby.a is used, so the CMake
# files next to it, which name the checkout that configured them, do not stop another worktree from reusing the
# directory.
build_dobby() {
  local dobby_src="$ROOT/third_party/dobby" dobby_build="$ROOT/build/dobby-arm64" dobby_commit stamp
  [[ -f "$dobby_src/CMakeLists.txt" ]] || die "third_party/dobby missing (run: git submodule update --init)"
  dobby_commit="$(git -C "$dobby_src" rev-parse HEAD 2>/dev/null)" || die "cannot read third_party/dobby commit"
  stamp="$dobby_commit+$(printf '%s\n' "${DOBBY_CMAKE_ARGS[@]}" | shasum -a 256 | cut -d' ' -f1)"
  if stamp_matches "$dobby_build" "$stamp" || reuse_from_worktree "$stamp" "$dobby_build"; then
    return 0
  fi
  rm -rf "$dobby_build"
  cmake -S "$dobby_src" -B "$dobby_build" "${DOBBY_CMAKE_ARGS[@]}" >/dev/null
  cmake --build "$dobby_build" --target dobby_static -j"$JOBS" >/dev/null
  printf '%s\n' "$stamp" >"$dobby_build/.gluon-stamp"
}

build_enabler() {
  log "Building the enabler (components/enabler)"
  build_dobby
  make -C "$ROOT/components/enabler" all DIST="$TOOL_DIST" OUT="$TOOL_DIST/lib" >/dev/null
}

build_launcher() {
  local logfile="$LOGS_DIR/launcher-swift.log" bin
  local -a swift_args=(-c release --arch arm64)
  log "Building the launcher (components/launcher, log: build/logs/launcher-swift.log)"
  (cd "$ROOT/components/launcher" && swift build "${swift_args[@]}") >"$logfile" 2>&1 || {
    tail -n 20 "$logfile"
    die "swift build failed (see $logfile)"
  }
  bin="$(cd "$ROOT/components/launcher" && swift build "${swift_args[@]}" --show-bin-path)"
  install -m 755 "$bin/gluon" "$TOOL_DIST/gluon"
}

install_manifests() {
  install -m 644 "$ROOT/manifests/compatibilitytool.vdf" "$TOOL_DIST/compatibilitytool.vdf"
  install -m 644 "$ROOT/manifests/toolmanifest.vdf" "$TOOL_DIST/toolmanifest.vdf"
}

main() {
  case "${1:-}" in
    "") ;;
    -h | --help) usage; exit 0 ;;
    *) unknown_argument "$1" ;;
  esac
  require_tool swift "swift not found (install the Xcode command line tools)"
  require_tool cmake
  # Rebuilt from empty, so nothing the tool no longer has lingers in it.
  rm -rf "$TOOL_DIST"
  mkdir -p "$TOOL_DIST" "$LOGS_DIR"
  build_launcher
  install_manifests
  build_enabler
  log "Done: $TOOL_DIST"
}

main "$@"
