# shellcheck shell=bash
# Shared helpers for the build and packaging scripts. Source it, never execute it:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
#
# Provides ROOT (the repository root), LOGS_DIR, WINE_LIBS_PREFIX, GSTREAMER_PREFIX, log/warn/die, require_tool,
# run_logged, comment_block and a few small utilities. It sets no shell options and has no side effects besides
# defining these names.
#
# Not used by the scripts that are copied into a staged runtime (gluon-setup.sh, install-steam.sh, import-gptk.sh,
# fetch-legacycompat.sh): those have to stay self-contained because scripts/lib does not ship with the runtime.
# Bash 3.2 compatible (macOS /bin/bash).

[[ -z "${_GLUON_COMMON_SH:-}" ]] || return 0
_GLUON_COMMON_SH=1

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LOGS_DIR="$ROOT/build/logs"
GLUON_ARCH="${GLUON_ARCH:-x86_64}"
# Where scripts/build-wine-libs.sh installs the libraries Wine is configured against.
WINE_LIBS_PREFIX="$ROOT/build/wine-libs-$GLUON_ARCH"
# Where scripts/build-gstreamer.sh installs GStreamer and what it needs, which Wine's winegstreamer is built against.
GSTREAMER_PREFIX="$ROOT/build/gstreamer-$GLUON_ARCH"
# shellcheck disable=SC2034 # the prefixes, arch and LOGS_DIR are read by the scripts that source this file.
readonly ROOT LOGS_DIR GLUON_ARCH WINE_LIBS_PREFIX GSTREAMER_PREFIX

# darwin_host_triple: autoconf host triple for GLUON_ARCH.
darwin_host_triple() {
  case "$GLUON_ARCH" in
    arm64) echo "aarch64-apple-darwin" ;;
    *) echo "x86_64-apple-darwin" ;;
  esac
}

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

# min_macos: the macOS deployment target of all native code, defined once in components/native.mk.
min_macos() { make -s --no-print-directory -f "$ROOT/components/native.mk" print-MIN_MACOS; }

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

# SBOM components shipped in the prebuilt runtime, read by runtime-hash.sh and runtime-artifact.sh.
# shellcheck disable=SC2034 # read by the scripts that source this file
readonly GLUON_RUNTIME_COMPONENTS=(
  wine-cx dxmt dxvk vkd3d-proton nettle gnutls freetype glib libffi pcre2 proxy-libintl gstreamer gst-plugins-base
  gst-plugins-good gst-plugins-bad gst-plugins-ugly ffmpeg gst-libav proton-lsteamclient dobby wine-mono
  wine-gecko-x86 wine-gecko-x86_64
)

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
# MinGW gcc and g++), so every build system compiles through ccache without its configuration naming it. The cache is
# ccache's own, shared by every checkout; paths under the repository root are hashed relative to it, so worktrees
# share hits.
use_compiler_cache() {
  local ccache bin tool
  local -a tools=(clang clang++ cc c++)
  [[ "${GLUON_CCACHE:-1}" != 0 ]] || return 0
  ccache="$(command -v ccache)" || return 0
  bin="$ROOT/build/ccache-bin"
  rm -rf "$bin"
  mkdir -p "$bin"
  if [[ "$GLUON_ARCH" != arm64 ]]; then
    tools+=(x86_64-w64-mingw32-gcc x86_64-w64-mingw32-g++ i686-w64-mingw32-gcc i686-w64-mingw32-g++)
  fi
  for tool in "${tools[@]}"; do
    if command -v "$tool" >/dev/null; then ln -s "$ccache" "$bin/$tool"; fi
  done
  export PATH="$bin:$PATH" CCACHE=1 CCACHE_BASEDIR="$ROOT" CCACHE_NOHASHDIR=1
  log "Compiling through ccache ($ccache)"
}
