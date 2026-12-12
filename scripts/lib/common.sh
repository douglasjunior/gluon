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
# Where scripts/build-wine-libs.sh installs the x86_64 libraries Wine is configured against.
WINE_LIBS_PREFIX="$ROOT/build/wine-libs-x86_64"
# Where scripts/build-gstreamer.sh installs GStreamer and what it needs, which Wine's winegstreamer is built against.
GSTREAMER_PREFIX="$ROOT/build/gstreamer-x86_64"
# shellcheck disable=SC2034 # the prefixes and LOGS_DIR are read by the scripts that source this file.
readonly ROOT LOGS_DIR WINE_LIBS_PREFIX GSTREAMER_PREFIX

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
