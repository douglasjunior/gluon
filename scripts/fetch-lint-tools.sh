#!/bin/bash
# Downloads and SHA-256-verifies pinned lint tools (clang-tidy, clang-format, shellcheck, swiftlint) for macOS arm64.
# Usage: ./scripts/fetch-lint-tools.sh <dest_dir>
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly LLVM_VERSION="23.1.5"
readonly LLVM_URL="https://github.com/llvm/llvm-project/releases/download/llvmorg-${LLVM_VERSION}/LLVM-${LLVM_VERSION}-macOS-ARM64.tar.xz"
readonly LLVM_SHA256="aba592b4a15e8f90c634c5367b51ec8418b8bcd2829865db331a17dc9418dcff"

readonly SHELLCHECK_VERSION="0.12.0"
readonly SHELLCHECK_URL="https://github.com/koalaman/shellcheck/releases/download/v${SHELLCHECK_VERSION}/shellcheck-v${SHELLCHECK_VERSION}.darwin.aarch64.tar.xz"
readonly SHELLCHECK_SHA256="4ea9ce683eb2a3350fb87940161b0c2c15e5d98dff3f410860401c9c9664c11a"

readonly SWIFTLINT_VERSION="0.65.1"
readonly SWIFTLINT_URL="https://github.com/realm/SwiftLint/releases/download/${SWIFTLINT_VERSION}/portable_swiftlint.zip"
readonly SWIFTLINT_SHA256="c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0"

usage() {
  comment_block <<'EOF'
Downloads and SHA-256-verifies pinned lint tools (clang-tidy, clang-format, shellcheck, swiftlint).

Usage: ./scripts/fetch-lint-tools.sh <dest_dir> [tool...]
  tool: clang-tidy, clang-format, shellcheck, or swiftlint (defaults to all; both clang tools come from one LLVM
  release)
EOF
}

fetch_and_verify() {
  local url="$1" expected="$2" out="$3" actual
  curl -fsSL -o "$out" "$url"
  actual="$(sha256_file "$out")"
  if [[ "$actual" != "$expected" ]]; then
    die "SHA-256 mismatch for $url (expected $expected, got $actual)"
  fi
}

# clang-tidy and clang-format come from the same LLVM release; clang-tidy also needs the compiler's own headers.
install_llvm_tools() {
  local dest="$1" tmp="$2"
  local llvm_major="${LLVM_VERSION%%.*}"
  local llvm_ver_re="version ${LLVM_VERSION//./\\.}"
  local tool current=1
  for tool in clang-tidy clang-format; do
    grep -q "$llvm_ver_re" < <("$dest/bin/$tool" --version 2>/dev/null || true) || current=0
  done
  if [[ "$current" == 0 ]]; then
    log "Fetching LLVM $LLVM_VERSION (clang-tidy, clang-format)"
    fetch_and_verify "$LLVM_URL" "$LLVM_SHA256" "$tmp/llvm.tar.xz"
    mkdir -p "$tmp/llvm"
    tar -xJf "$tmp/llvm.tar.xz" -C "$tmp/llvm" --strip-components=1 \
      "LLVM-${LLVM_VERSION}-macOS-ARM64/bin/clang-tidy" \
      "LLVM-${LLVM_VERSION}-macOS-ARM64/bin/clang-format" \
      "LLVM-${LLVM_VERSION}-macOS-ARM64/lib/clang/${llvm_major}/include"
    rm -rf "${dest:?}/lib"
    mkdir -p "$dest/lib/clang/${llvm_major}"
    cp -f "$tmp/llvm/bin/clang-tidy" "$tmp/llvm/bin/clang-format" "$dest/bin/"
    chmod +x "$dest/bin/clang-tidy" "$dest/bin/clang-format"
    cp -Rf "$tmp/llvm/lib/clang/${llvm_major}/include" "$dest/lib/clang/${llvm_major}/"
  fi
  for tool in clang-tidy clang-format; do
    grep -q "$llvm_ver_re" < <("$dest/bin/$tool" --version) || die "unexpected $tool version"
  done
}

install_shellcheck() {
  local dest="$1" tmp="$2"
  local sc_ver_re="version: ${SHELLCHECK_VERSION//./\\.}"
  if [[ ! -x "$dest/bin/shellcheck" ]] || ! grep -q "$sc_ver_re" < <("$dest/bin/shellcheck" --version 2>/dev/null || true); then
    log "Fetching shellcheck $SHELLCHECK_VERSION"
    fetch_and_verify "$SHELLCHECK_URL" "$SHELLCHECK_SHA256" "$tmp/shellcheck.tar.xz"
    tar -xJf "$tmp/shellcheck.tar.xz" -C "$tmp"
    cp -f "$tmp/shellcheck-v${SHELLCHECK_VERSION}/shellcheck" "$dest/bin/shellcheck"
    chmod +x "$dest/bin/shellcheck"
  fi
  grep -q "$sc_ver_re" < <("$dest/bin/shellcheck" --version) || die "unexpected shellcheck version"
}

install_swiftlint() {
  local dest="$1" tmp="$2"
  local sl_ver_re="^${SWIFTLINT_VERSION//./\\.}$"
  if [[ ! -x "$dest/bin/swiftlint" ]] || ! grep -qE "$sl_ver_re" < <("$dest/bin/swiftlint" --version 2>/dev/null || true); then
    log "Fetching swiftlint $SWIFTLINT_VERSION"
    fetch_and_verify "$SWIFTLINT_URL" "$SWIFTLINT_SHA256" "$tmp/swiftlint.zip"
    unzip -q -o "$tmp/swiftlint.zip" swiftlint -d "$dest/bin"
    chmod +x "$dest/bin/swiftlint"
  fi
  grep -qE "$sl_ver_re" < <("$dest/bin/swiftlint" --version) || die "unexpected swiftlint version"
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
  fi
  [[ $# -ge 1 && -n "$1" ]] || bad_usage "usage: $0 <dest_dir> [tool...]"
  [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]] || \
    die "pinned lint tools are only published for macOS arm64 (got $(uname -s)/$(uname -m))"

  local dest="$1"
  shift
  local tools=("$@")
  if [[ ${#tools[@]} -eq 0 ]]; then
    tools=(clang-tidy shellcheck swiftlint)  # clang-tidy brings clang-format
  fi

  local tool
  for tool in "${tools[@]}"; do
    case "$tool" in
      clang-tidy | clang-format | shellcheck | swiftlint) ;;
      *) bad_usage "unknown tool: $tool (expected clang-tidy, clang-format, shellcheck, or swiftlint)" ;;
    esac
  done

  mkdir -p "$dest/bin" "$dest/lib" "$ROOT/build"
  _LINT_TOOLS_TMP="$(mktemp -d "$ROOT/build/gluon-lint-tools.XXXXXX")"
  trap 'rm -rf "${_LINT_TOOLS_TMP:-}"' EXIT

  for tool in "${tools[@]}"; do
    case "$tool" in
      clang-tidy | clang-format) install_llvm_tools "$dest" "$_LINT_TOOLS_TMP" ;;
      shellcheck) install_shellcheck "$dest" "$_LINT_TOOLS_TMP" ;;
      swiftlint) install_swiftlint "$dest" "$_LINT_TOOLS_TMP" ;;
    esac
  done
  log "Pinned lint tool(s) ready in $dest/bin (${tools[*]})"
}

main "$@"
