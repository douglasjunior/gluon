#!/bin/bash
# Static checks run locally, by smoke.sh and in CI.
#
# Usage: ./scripts/lint.sh [--strict] [--no-commits] [--commits-only] [--help]
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

STRICT=0
CHECK_COMMITS=1
COMMITS_ONLY=0
[[ "${CI:-}" != "true" ]] || STRICT=1
FAILED=0
LINT_TOOLS_DIR="${GLUON_LINT_TOOLS_DIR:-$ROOT/build/lint-tools}"
# Commit and PR titles are what lands on main (squash merge appends " (#N)" to the PR title).
readonly SUBJECT_MAX=72
readonly SUBJECT_PATTERN='^(feat|fix|docs|build|test|refactor|chore|ci)(\([a-z0-9_-]+\))?: [a-z0-9].*[^.]$'

usage() {
  comment_block <<'EOF'
Static checks run locally, by smoke.sh and in CI.

Usage: ./scripts/lint.sh [--strict] [--no-commits] [--commits-only] [--help]
  --strict        fail when a pinned linter cannot be fetched (default in CI)
  --no-commits    skip the commit subject check
  --commits-only  check only commit subjects, or the PR title when GLUON_LINT_PR_TITLE is set

Commits checked: GLUON_LINT_COMMIT_RANGE if set, else the commits not yet pushed (or not yet on origin/main).
The linters are the pinned builds from scripts/fetch-lint-tools.sh, fetched into build/lint-tools on first use.
EOF
}

pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s: %s\n' "$1" "$2" >&2; FAILED=1; }
skip_or_fail() {
  if [[ "$STRICT" == 1 ]]; then fail "$1" "$2 (required in strict mode)"; else printf 'SKIP %s: %s\n' "$1" "$2"; fi
}

# Prints the path of a pinned linter, fetching it on first use; prints nothing when it is unavailable here.
lint_tool() {
  local tool="$1"
  if [[ ! -x "$LINT_TOOLS_DIR/bin/$tool" ]]; then
    "$ROOT/scripts/fetch-lint-tools.sh" "$LINT_TOOLS_DIR" "$tool" >/dev/null 2>&1 || true
  fi
  [[ ! -x "$LINT_TOOLS_DIR/bin/$tool" ]] || printf '%s\n' "$LINT_TOOLS_DIR/bin/$tool"
}

check_subject() {
  local subject="$1" max="$2"
  if [[ "${#subject}" -gt "$max" ]]; then
    fail "commit-subjects" "longer than $max characters: $subject"
  elif ! grep -Eq "$SUBJECT_PATTERN" <<<"$subject"; then
    fail "commit-subjects" "not a Conventional Commit subject: $subject"
  else
    return 0
  fi
  return 1
}

default_commit_range() {
  if git rev-parse --verify --quiet '@{u}' >/dev/null; then
    echo '@{u}..HEAD'
  elif git rev-parse --verify --quiet origin/main >/dev/null; then
    echo 'origin/main..HEAD'
  else
    echo 'HEAD~1..HEAD'
  fi
}

check_commits() {
  if [[ -n "${GLUON_LINT_PR_TITLE:-}" ]]; then
    local suffix=" (#${GLUON_LINT_PR_NUMBER:-0})"
    check_subject "$GLUON_LINT_PR_TITLE" $((SUBJECT_MAX - ${#suffix})) && pass "commit-subjects (PR title)"
    return 0
  fi
  local range="${GLUON_LINT_COMMIT_RANGE:-$(default_commit_range)}" subjects subject ok=1
  subjects="$(git log --no-merges --format=%s "$range")" || { fail "commit-subjects" "invalid range $range"; return 0; }
  while IFS= read -r subject; do
    [[ -z "$subject" ]] || check_subject "$subject" "$SUBJECT_MAX" || ok=0
  done <<<"$subjects"
  [[ "$ok" == 0 ]] || pass "commit-subjects ($range)"
}

# AGENTS.md: no proprietary binaries in git, and no Proton/Steam/Mac/Apple in the names users see.
check_tracked_files_and_names() {
  if grep -Eqi 'd3dmetal|crossover|\.(dylib|dll|exe|dmg|so|a)$' <<<"$(git ls-files)"; then
    fail "tracked-files" "proprietary or binary file tracked in git"
  else
    pass "tracked-files"
  fi
  if grep -Eqi '"display_name"[[:space:]]+"[^"]*(proton|steam|mac|apple)' manifests/*.vdf; then
    fail "artifact-names" "a compatibility tool display name uses a reserved word"
  else
    pass "artifact-names"
  fi
}

check_shell() {
  local scripts=(scripts/*.sh scripts/lib/*.sh components/app/build-app.sh) shellcheck
  if bash -n "${scripts[@]}"; then pass "bash-syntax"; else fail "bash-syntax" "bash -n failed"; fi
  shellcheck="$(lint_tool shellcheck)"
  if [[ -z "$shellcheck" ]]; then
    skip_or_fail "shellcheck" "pinned shellcheck unavailable on this machine"
  elif "$shellcheck" -x -P SCRIPTDIR "${scripts[@]}"; then
    pass "shellcheck"
  else
    fail "shellcheck" "see the output above"
  fi
}

check_localization() {
  if plutil -lint components/app/Resources/pt-BR.lproj/Localizable.strings >/dev/null; then
    pass "localization"
  else
    fail "localization" "pt-BR Localizable.strings does not parse"
  fi
}

# Each native component lints its sources with the same flags it builds them with (make tidy).
check_native() {
  local clang_tidy component ok=1
  clang_tidy="$(lint_tool clang-tidy)"
  if [[ -z "$clang_tidy" ]]; then
    skip_or_fail "clang-tidy" "pinned clang-tidy unavailable on this machine"
    return
  fi
  for component in enabler overlay-shim overlay-glfix overlay-loader lsteamclient steam-shim; do
    make -s -C "components/$component" tidy CLANG_TIDY="$clang_tidy" || ok=0
  done
  if [[ "$ok" == 1 ]]; then pass "clang-tidy"; else fail "clang-tidy" "see the output above"; fi
}

# One C and Objective-C style (.clang-format) for every native component.
check_format() {
  local clang_format
  clang_format="$(lint_tool clang-format)"
  if [[ -z "$clang_format" ]]; then
    skip_or_fail "clang-format" "pinned clang-format unavailable on this machine"
    return
  fi
  if git ls-files -z -- 'components/*.c' 'components/*.h' 'components/*.m' |
     xargs -0 "$clang_format" --dry-run --Werror; then
    pass "clang-format"
  else
    fail "clang-format" "run $clang_format -i on the files above"
  fi
}

# Code injected into Steam and games must not export symbols that could collide with the host's: the enabler of the
# tool, and the overlay libraries of every runtime that is built.
check_dylib_exports() {
  local lib shim_exports checked=0 ok=1
  if [[ -f "$TOOL_DIST/lib/libgluon_enabler.dylib" ]]; then
    [[ -z "$(nm -gU -arch arm64 "$TOOL_DIST/lib/libgluon_enabler.dylib")" ]] || ok=0
    checked=1
  fi
  for lib in dist/runtimes/*/lib; do
    [[ -f "$lib/libgluon_overlay_shim.dylib" ]] || continue
    shim_exports="$(nm -gU -arch arm64 "$lib/libgluon_overlay_shim.dylib" | awk '{print $NF}' | sort | xargs)"
    if [[ -n "$(nm -gU -arch arm64 "$lib/libgluon_overlay_glfix.dylib")" ]] ||
       [[ -n "$(nm -gU -arch arm64 "$lib/libgluon_overlay_loader.dylib")" ]] ||
       [[ "$shim_exports" != "_gluon_overlay_shim_install _gluon_overlay_shim_set_active" ]]; then
      ok=0
    fi
    checked=1
  done
  if [[ "$checked" == 0 ]]; then
    printf 'SKIP dylib-exports: neither dist/tool nor a runtime is built\n'
  elif [[ "$ok" == 1 ]]; then
    pass "dylib-exports"
  else
    fail "dylib-exports" "a dylib exports more than its declared entry points"
  fi
}

# The runtime format has one owner per side, and the two must agree: a runtime the catalog publishes with the shell
# side's number is installed only by an app with the same Swift number (ADR 0057).
check_runtime_format() {
  local shell_side swift_side
  shell_side="$(scripts/runtime-hash.sh --format)"
  swift_side="$(sed -n 's/^ *public static let format = \([0-9][0-9]*\)$/\1/p' \
    components/launcher/Sources/GluonKit/Runtime/RuntimeMarker.swift)"
  if [[ -n "$shell_side" && "$shell_side" == "$swift_side" ]]; then
    pass "runtime-format"
  else
    fail "runtime-format" "RUNTIME_FORMAT in scripts/runtime-hash.sh ($shell_side) is not RuntimeMarker.format ($swift_side)"
  fi
}

check_swift() {
  local swiftlint
  swiftlint="$(lint_tool swiftlint)"
  if [[ -z "$swiftlint" ]]; then
    skip_or_fail "swiftlint" "pinned swiftlint unavailable on this machine"
  elif "$swiftlint" lint --quiet --strict --config .swiftlint.yml; then
    pass "swiftlint"
  else
    fail "swiftlint" "see the output above"
  fi
}

main() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --strict) STRICT=1 ;;
      --no-commits) CHECK_COMMITS=0 ;;
      --commits-only) COMMITS_ONLY=1 ;;
      -h | --help) usage; exit 0 ;;
      *) unknown_argument "$arg" ;;
    esac
  done
  cd "$ROOT"
  [[ "$CHECK_COMMITS" == 0 ]] || check_commits
  if [[ "$COMMITS_ONLY" == 0 ]]; then
    check_tracked_files_and_names
    check_shell
    check_localization
    check_native
    check_format
    check_dylib_exports
    check_runtime_format
    check_swift
  fi
  exit "$FAILED"
}

main "$@"
