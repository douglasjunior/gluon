# shellcheck shell=bash
# Shared helpers for the build and packaging scripts. Source it, never execute it:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
#
# Provides ROOT (the repository root), LOGS_DIR, TOOL_DIST, the variant selection (use_variant and the names it
# derives), log/warn/die, require_tool, run_logged, comment_block, the signing helpers and a few small utilities. It
# sets no shell options; besides defining these names it only selects the variant in VARIANT (default cx) and exports
# it.
# Bash 3.2 compatible (macOS /bin/bash).

[[ -z "${_GLUON_COMMON_SH:-}" ]] || return 0
_GLUON_COMMON_SH=1

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LOGS_DIR="$ROOT/build/logs"
# The Steam compatibility tool scripts/build-tool.sh builds: the launcher, the manifests and the enabler.
TOOL_DIST="$ROOT/dist/tool"
# shellcheck disable=SC2034 # read by the scripts that source this file
readonly ROOT LOGS_DIR TOOL_DIST

# The bundle id of the arm64 variant's wine.app (patches/wine-arm64), the App ID of its provisioning profile.
# shellcheck disable=SC2034 # read by the scripts that source this file
readonly WINE_APP_BUNDLE_ID="io.github.douglasjunior.gluon.wine"

# Prefix of die() messages (a script may set its own name) and whether log() writes to stderr (for scripts whose
# stdout is data).
DIE_PREFIX="ERROR"
LOG_TO_STDERR=0

log() {
  if [[ "$LOG_TO_STDERR" == 1 ]]; then
    echo "==> $*" >&2
  else
    echo "==> $*"
  fi
}

warn() { echo "WARN: $*" >&2; }

die() {
  echo "$DIE_PREFIX: $*" >&2
  exit 1
}

# bad_usage <message>: reports a command line error on stderr and exits with status 2.
bad_usage() {
  echo "$*" >&2
  exit 2
}

# unknown_argument <argument>: bad_usage for an option the script does not know.
unknown_argument() { bad_usage "unknown argument: $1 (see --help)"; }

# require_tool <tool> [message]: dies unless <tool> is on PATH.
require_tool() {
  command -v "$1" >/dev/null || die "${2:-$1 is required}"
}

# run_logged <log file> <failure message> <command...>: runs the command with stdout and stderr in the log file and
# dies with the message when it fails.
run_logged() {
  local logfile="$1" failure="$2"
  shift 2
  "$@" >"$logfile" 2>&1 || die "$failure"
}

# comment_block: reads plain text on stdin and prints it as a shell comment block ("# line", "#" for empty lines).
# Scripts keep their --help text in a usage() heredoc and print it this way, so the help matches the header style.
comment_block() {
  sed -e 's/^/# /' -e 's/^# $/#/'
}

# cpu_count: number of logical CPUs, for make -j.
cpu_count() { sysctl -n hw.ncpu; }

# min_macos [variant]: the macOS deployment target of the variant's build (default: $VARIANT, else cx). cx takes the
# one of all native code from components/native.mk; arm64 needs macOS 26, where Wine's loader gets the posix_spawn
# 4 KB page-size attribute FEX needs. components/launcher's WineVariant.minimumMacOS must say the same.
min_macos() {
  case "${1:-${VARIANT:-cx}}" in
    arm64) echo 26.0 ;;
    *) make -s --no-print-directory -f "$ROOT/components/native.mk" print-MIN_MACOS ;;
  esac
}

# default_version: the version of app builds made without --version (development builds).
default_version() { echo 0.1.0; }

# proprietary_graphics_files <dir>: prints the D3DMetal / GPTK files under dir, which Gluon must never ship.
proprietary_graphics_files() { find "$1" \( -iname '*d3dmetal*' -o -iname 'libd3dshared*' \) -print; }

# sha256_file <file>: hex SHA-256 of the file.
sha256_file() { shasum -a 256 "$1" | cut -d' ' -f1; }

# absolute_path <path> <base>: <path> if it is absolute, otherwise <base>/<path>.
absolute_path() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *) printf '%s\n' "$2/$1" ;;
  esac
}

# gnu_arch <arch>: the GNU / Windows name of a Mach-O architecture (arm64 -> aarch64), as autoconf triples, meson,
# FFmpeg and Wine's lib/wine/<arch>-unix and <arch>-windows directories spell it.
gnu_arch() {
  case "$1" in
    arm64) echo aarch64 ;;
    *) echo "$1" ;;
  esac
}

# use_variant <cx|arm64>: selects the runtime variant the build scripts work on and derives everything that depends
# on it. build.sh calls it with its --variant and exports VARIANT, so the scripts it runs select the same one when
# they source this file.
#   VARIANT            the variant
#   MAC_ARCH           the Mach-O architecture of the variant's Unix side (Wine's loader and the libraries it loads):
#                      x86_64 under Rosetta 2 for cx, arm64 for arm64
#   DIST               the variant's runtime tree, dist/runtimes/<variant>
#   WINE_SRC           the extracted and patched Wine source, WINE_BUILD its build tree
#   WINE_LIBS_PREFIX   where scripts/build-wine-libs.sh installs the libraries Wine is configured against
#   GSTREAMER_PREFIX   where scripts/build-gstreamer.sh installs GStreamer, which winegstreamer is built against
# shellcheck disable=SC2034 # the names it sets are read by the scripts that source this file
use_variant() {
  case "$1" in
    cx) MAC_ARCH=x86_64 ;;
    arm64) MAC_ARCH=arm64 ;;
    *) die "unknown variant '$1' (cx or arm64)" ;;
  esac
  VARIANT="$1"
  DIST="$ROOT/dist/runtimes/$VARIANT"
  WINE_SRC="$ROOT/third_party/wine-$VARIANT"
  WINE_BUILD="$ROOT/build/wine-$VARIANT"
  WINE_LIBS_PREFIX="$ROOT/build/wine-libs-$MAC_ARCH"
  GSTREAMER_PREFIX="$ROOT/build/gstreamer-$MAC_ARCH"
  export VARIANT
}

# darwin_host_triple: autoconf host triple of the variant's Unix side.
darwin_host_triple() { echo "$(gnu_arch "$MAC_ARCH")-apple-darwin"; }

# runtime_components <variant>: the SBOM components a variant's runtime is built from, one per line. They are inputs
# of its hash (runtime-hash.sh) and listed in its SBOM (runtime-artifact.sh).
runtime_components() {
  printf '%s\n' dxmt llvm-project dxvk vkd3d-proton nettle gnutls freetype glib libffi pcre2 proxy-libintl gstreamer \
    gst-plugins-base gst-plugins-good gst-plugins-bad gst-plugins-ugly ffmpeg gst-libav proton-lsteamclient \
    wine-gecko-x86 wine-gecko-x86_64
  case "$1" in
    cx) printf '%s\n' wine-cx wine-mono ;;
    arm64)
      printf '%s\n' wine-arm64 wine-mono-arm64 llvm-mingw fex-darwin fex fex-fmt fex-range-v3 fex-rpmalloc \
        fex-unordered-dense fex-xxhash fex-cpp-optparse
      ;;
    *) die "unknown variant '$1' (cx or arm64)" ;;
  esac
}

# mono_component <variant>: the Wine Mono release the variant's Wine asks for (dlls/mscoree): arm64 needs the build
# with arm64 PE code.
mono_component() {
  case "$1" in
    arm64) echo wine-mono-arm64 ;;
    *) echo wine-mono ;;
  esac
}

# mono_release <variant>: the directory name of that release under share/wine/mono.
mono_release() { echo "wine-mono-$("$ROOT/scripts/deps.sh" get "$(mono_component "$1")" version)"; }

# gecko_release <x86|x86_64>: the directory name of a Wine Gecko release under share/wine/gecko (component
# wine-gecko-<arch>).
gecko_release() { echo "wine-gecko-$("$ROOT/scripts/deps.sh" get "wine-gecko-$1" version)-$1"; }

# Where ensure_llvm_mingw extracts the pinned llvm-mingw toolchain, which builds the arm64 variant's PE code and FEX.
# shellcheck disable=SC2034 # read by the scripts that source this file
readonly LLVM_MINGW="$ROOT/build/llvm-mingw"

# ensure_llvm_mingw: fetches the pinned llvm-mingw archive and extracts it into LLVM_MINGW, unless the directory was
# extracted from that archive (its stamp is the archive's SHA-256).
ensure_llvm_mingw() {
  local deps="$ROOT/scripts/deps.sh" sha archive part="$LLVM_MINGW.part"
  sha="$("$deps" get llvm-mingw sha256)"
  stamp_matches "$LLVM_MINGW" "$sha" && return 0
  archive="$("$deps" fetch llvm-mingw "$ROOT/build/dl/$("$deps" get llvm-mingw file)")"
  log "Extracting llvm-mingw $("$deps" get llvm-mingw version) into build/llvm-mingw"
  rm -rf "$part"
  mkdir -p "$part"
  tar -xJf "$archive" --strip-components=1 -C "$part" || { rm -rf "$part"; die "could not extract $archive"; }
  printf '%s\n' "$sha" >"$part/.gluon-stamp"
  rm -rf "$LLVM_MINGW"
  mv "$part" "$LLVM_MINGW"
}

# codesign_identity: the SHA-1 of the Developer ID Application identity to sign with: GLUON_SIGN_IDENTITY (a SHA-1 or
# a name found in the keychains), else the "Developer ID Application: ... (<APPLE_TEAM_ID>)" identity in the
# keychains. Prints nothing when there is none.
codesign_identity() {
  local identities wanted="${GLUON_SIGN_IDENTITY:-}"
  if [[ "$wanted" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    echo "$wanted"
    return 0
  fi
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  if [[ -n "$wanted" && "$wanted" != - ]]; then
    grep -F -- "$wanted" <<<"$identities" | grep -Eo '[0-9A-F]{40}' | head -1 || true
  elif [[ -n "${APPLE_TEAM_ID:-}" ]]; then
    grep "\"Developer ID Application: .*($APPLE_TEAM_ID)\"" <<<"$identities" | grep -Eo '[0-9A-F]{40}' | head -1 || true
  fi
}

# notarization_configured: whether APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD and APPLE_TEAM_ID are all set.
notarization_configured() {
  [[ -n "${APPLE_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" && -n "${APPLE_TEAM_ID:-}" ]]
}

# notarize_file <file> <json log>: submits a DMG or zip to Apple's notary service and waits for the verdict; dies with
# the notary log when it is not accepted. The credentials go to notarytool only, never to the output.
notarize_file() {
  local file="$1" json="$2" status id
  local -a credentials=(--apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID")
  xcrun notarytool submit "$file" "${credentials[@]}" --wait --output-format json >"$json" || true
  status="$(jq -r '.status // empty' "$json" 2>/dev/null || true)"
  if [[ "$status" != Accepted ]]; then
    id="$(jq -r '.id // empty' "$json" 2>/dev/null || true)"
    if [[ -n "$id" ]]; then xcrun notarytool log "$id" "${credentials[@]}" >&2 || true; fi
    die "notarization of $(basename "$file") failed (status: ${status:-unknown}; see $json)"
  fi
}

# wine_app_entitlements: the entitlements of the arm64 variant's wine.app, from its patched Wine source
# (patches/wine-arm64), so the build and the release sign it with the same ones.
wine_app_entitlements() { echo "$ROOT/third_party/wine-arm64/loader/wine_arm64_entitlements.plist"; }

# provisioning_profile_app_id <profile>: the App ID (<team id>.<bundle id>) a provisioning profile is for. The key
# is com.apple.application-identifier, which plutil's dotted key paths cannot address, so PlistBuddy reads it.
provisioning_profile_app_id() {
  local plist app_id
  plist="$(mktemp "${TMPDIR:-/tmp}/gluon-profile.XXXXXX")" || return 1
  if security cms -D -i "$1" >"$plist" 2>/dev/null &&
    app_id="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "$plist" 2>/dev/null)"; then
    rm -f "$plist"
    printf '%s\n' "$app_id"
  else
    rm -f "$plist"
    return 1
  fi
}

# sign_wine_app <wine.app> <identity> [<provisioning profile>]: signs the arm64 variant's wine.app as a whole, with
# the hardened runtime, its own entitlements and, when given, the provisioning profile embedded. The profile grants
# its restricted entitlements (4 KB pages for FEX); it must name WINE_APP_BUNDLE_ID. Nothing may sign the files inside
# the bundle afterwards, or it loses its entitlements.
sign_wine_app() {
  local app="$1" identity="$2" profile="${3:-}" entitlements bundle_id app_id
  entitlements="$(wine_app_entitlements)"
  [[ -f "$entitlements" ]] || die "$entitlements is missing (./scripts/build.sh --variant=arm64 extracts it)"
  bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
  [[ "$bundle_id" == "$WINE_APP_BUNDLE_ID" ]] || die "$app has bundle id $bundle_id, expected $WINE_APP_BUNDLE_ID"
  if [[ -n "$profile" ]]; then
    app_id="$(provisioning_profile_app_id "$profile")" || die "could not read the provisioning profile $profile"
    [[ "${app_id#*.}" == "$WINE_APP_BUNDLE_ID" ]] || die "$profile is for $app_id, not $WINE_APP_BUNDLE_ID"
    cp -f "$profile" "$app/Contents/embedded.provisionprofile"
  fi
  if [[ "$identity" == - ]]; then
    codesign --force --sign - --entitlements "$entitlements" "$app" >/dev/null || die "codesign failed for $app"
  else
    codesign --force --timestamp --options runtime --entitlements "$entitlements" --sign "$identity" "$app" \
      >/dev/null || die "codesign failed for $app"
  fi
}

# use_homebrew_bison_flex: Homebrew's bison/flex are newer than the system ones.
use_homebrew_bison_flex() {
  export PATH="/opt/homebrew/opt/bison/bin:/opt/homebrew/opt/flex/bin:$PATH"
}

# stamp_matches <dir> <stamp>: whether <dir>/.gluon-stamp, which a cached step writes once its output there is
# complete, holds <stamp>.
stamp_matches() {
  [[ "$(cat "$1/.gluon-stamp" 2>/dev/null || true)" == "$2" ]]
}

# worktree_reuse_enabled: false when GLUON_REUSE_WORKTREES=0 asks this worktree to build everything itself.
worktree_reuse_enabled() {
  [[ "${GLUON_REUSE_WORKTREES:-1}" != 0 ]]
}

# other_worktrees: the other checkouts of this repository (git worktrees), the main one first, one absolute path per
# line. Worktrees whose directory is gone are left out.
other_worktrees() {
  local self wt
  self="$(cd "$ROOT" && pwd -P)"
  git -C "$ROOT" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' | while IFS= read -r wt; do
    if [[ -d "$wt" && "$(cd "$wt" && pwd -P)" != "$self" ]]; then printf '%s\n' "$wt"; fi
  done
}

# clone_tree <source> <dest>: copies a file or directory to <dest>, which must not exist, with APFS clones (no space
# used until a file changes) where the volume allows it. Modification times are kept, so make sees a copied build
# tree as up to date. On failure nothing is left at <dest>.
clone_tree() {
  mkdir -p "$(dirname "$2")"
  cp -cRp "$1" "$2" 2>/dev/null && return 0
  rm -rf "$2"
  cp -Rp "$1" "$2" && return 0
  rm -rf "$2"
  return 1
}

# reuse_from_worktree <stamp> <dir>...: replaces the directories (paths inside this checkout) with their copies in the
# first other worktree where all of them hold <stamp>, and returns 1 when no worktree has them. A cached step calls it
# after its own stamp check, before it builds. What may be reused this way: docs/BUILDING.md, "Worktrees and the
# compiler cache".
reuse_from_worktree() {
  local stamp="$1" peer
  shift
  worktree_reuse_enabled || return 1
  while IFS= read -r peer; do
    if copy_from_peer "$peer" "$stamp" "$@"; then
      # On stderr: the scripts that call it may have their stdout discarded (build.sh runs build-wine-libs.sh that way).
      log "Reused ${*#"$ROOT"/} from $peer" >&2
      return 0
    fi
  done < <(other_worktrees)
  return 1
}

# copy_from_peer <worktree> <stamp> <dir>...: copies each directory from the same place in <worktree> to <dir>.reuse
# and, once every copy holds <stamp>, puts all of them in place. Otherwise it removes the copies and returns 1, so the
# directories are either all replaced or all left as they were.
copy_from_peer() {
  local peer="$1" stamp="$2" dir copy
  shift 2
  for dir in "$@"; do
    stamp_matches "$peer/${dir#"$ROOT"/}" "$stamp" || return 1
  done
  for dir in "$@"; do
    rm -rf "$dir.reuse"
    # The stamp is checked again on the copy: the other worktree may have started rebuilding while it was copied.
    if ! clone_tree "$peer/${dir#"$ROOT"/}" "$dir.reuse" || ! stamp_matches "$dir.reuse" "$stamp"; then
      for copy in "$@"; do rm -rf "$copy.reuse"; done
      return 1
    fi
  done
  for dir in "$@"; do
    rm -rf "$dir"
    mv "$dir.reuse" "$dir" || die "could not move $dir.reuse to $dir"
  done
}

# use_compiler_cache: when ccache is installed (GLUON_CCACHE=0 turns it off), puts build/ccache-bin first on PATH. It
# holds a link to ccache for each C and C++ compiler the builds call by name and that is installed (clang, cc, the
# MinGW gcc and g++), so every build system compiles through ccache without its configuration naming it. llvm-mingw's
# target wrappers (i686-w64-mingw32-clang and the others the arm64 build uses) call their clang by absolute path, so no
# link reaches them; they run it through ccache themselves when CCACHE is set. The cache is ccache's own, shared by
# every checkout; paths under the repository root are hashed relative to it, so worktrees share hits.
use_compiler_cache() {
  local ccache bin tool
  local -a tools=(clang clang++ cc c++)
  [[ "${GLUON_CCACHE:-1}" != 0 ]] || return 0
  ccache="$(command -v ccache)" || return 0
  bin="$ROOT/build/ccache-bin"
  rm -rf "$bin"
  mkdir -p "$bin"
  if [[ "$VARIANT" == cx ]]; then
    tools+=(x86_64-w64-mingw32-gcc x86_64-w64-mingw32-g++ i686-w64-mingw32-gcc i686-w64-mingw32-g++)
  fi
  for tool in "${tools[@]}"; do
    if command -v "$tool" >/dev/null; then ln -s "$ccache" "$bin/$tool"; fi
  done
  export PATH="$bin:$PATH" CCACHE_BASEDIR="$ROOT" CCACHE_NOHASHDIR=1 CCACHE=1
  log "Compiling through ccache ($ccache)"
}

use_variant "${VARIANT:-cx}"
