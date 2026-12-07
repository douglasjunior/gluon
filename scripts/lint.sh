#!/bin/bash
# Repository lint and design-rule guardrails.
# Usage: ./scripts/lint.sh [--strict] [--help]
#   --strict  fail if optional linters (clang-tidy, swiftlint, shellcheck) are not installed (used in CI).
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

STRICT=0
[[ "${CI:-}" != "true" ]] || STRICT=1
FAILED=0

usage() {
  comment_block <<'EOF'
Repository lint and design-rule guardrails.

Usage: ./scripts/lint.sh [--strict] [--help]
  --strict  fail if clang-tidy, swiftlint or shellcheck is absent (default in CI)
EOF
}

for arg in "$@"; do
  case "$arg" in
    --strict) STRICT=1 ;;
    -h | --help) usage; exit 0 ;;
    *) unknown_argument "$arg" ;;
  esac
done

pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s — %s\n' "$1" "$2" >&2; FAILED=1; }
skip_or_fail() {
  if [[ "$STRICT" == 1 ]]; then
    fail "$1" "$2 (required in strict/CI mode)"
  else
    printf 'SKIP %s — %s\n' "$1" "$2"
  fi
}

check_commits() {
  local range="${GLUON_LINT_COMMIT_RANGE:-}"
  if [[ -z "$range" ]]; then
    if git -C "$ROOT" rev-parse --verify '@{u}' >/dev/null 2>&1; then
      range='@{u}..HEAD'
    else
      range='HEAD~1..HEAD'
    fi
  fi
  local bad=0 msg
  while IFS= read -r msg; do
    [[ -n "$msg" ]] || continue
    if [[ "${#msg}" -gt 72 ]]; then
      fail "commit-length" "subject > 72 chars (${#msg}): $msg"
      bad=1
    fi
    if ! printf '%s\n' "$msg" | grep -Eq '^(feat|fix|docs|build|test|refactor|chore|ci)(\([a-z0-9_-]+\))?: [a-z0-9].*[^.]$'; then
      fail "commit-format" "not Conventional Commit: $msg"
      bad=1
    fi
  done < <(git -C "$ROOT" log --format=%s "$range" 2>/dev/null || true)
  [[ "$bad" == 1 ]] || pass "commit-subjects ($range)"
}

check_proprietary_and_naming() {
  if git -C "$ROOT" ls-files | grep -Eqi 'd3dmetal|crossover'; then
    fail "proprietary-binaries" "d3dmetal or crossover reference in git index"
  else
    pass "proprietary-binaries"
  fi

  local bad_names
  bad_names="$(find "$ROOT/manifests" -maxdepth 1 -type f -exec basename {} \; | grep -Ei 'proton|steam|mac|apple' || true)"
  if [[ -n "$bad_names" ]]; then
    fail "artifact-naming" "disallowed word in manifest filename(s): $bad_names"
  else
    pass "artifact-naming"
  fi
}

check_shell() {
  if bash -n "$ROOT"/scripts/*.sh "$ROOT"/scripts/lib/*.sh "$ROOT"/components/app/build-app.sh; then
    pass "bash-syntax"
  else
    fail "bash-syntax" "bash -n failed"
  fi

  if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -x "$ROOT"/scripts/*.sh "$ROOT"/scripts/lib/*.sh "$ROOT"/components/app/build-app.sh; then
      pass "shellcheck"
    else
      fail "shellcheck" "shellcheck reported issues"
    fi
  else
    skip_or_fail "shellcheck" "shellcheck not installed"
  fi
}

check_localization() {
  if plutil -lint "$ROOT/components/app/Resources/pt-BR.lproj/Localizable.strings" >/dev/null; then
    pass "plutil-strings"
  else
    fail "plutil-strings" "Localizable.strings lint failed"
  fi
}

check_c_tidy() {
  if ! command -v clang-tidy >/dev/null 2>&1; then
    skip_or_fail "clang-tidy" "clang-tidy not installed"
    return
  fi
  local sdk
  sdk="$(xcrun --show-sdk-path 2>/dev/null || true)"
  local common_flags=(-std=c11 ${sdk:+-isysroot "$sdk"})
  local ok=1
  clang-tidy "$ROOT"/components/enabler/core/*.c "$ROOT"/components/enabler/locator/*.c \
    "$ROOT"/components/enabler/features/*.c \
    -- "${common_flags[@]}" -I"$ROOT/components/enabler" -I"$ROOT/components/shared" \
    -I"$ROOT/third_party/dobby/include" || ok=0
  clang-tidy "$ROOT"/components/overlay-shim/*.c \
    -- "${common_flags[@]}" -I"$ROOT/components/overlay-shim" || ok=0
  clang-tidy "$ROOT/components/overlay-glfix/overlay_glfix.c" \
    -- "${common_flags[@]}" || ok=0
  clang-tidy "$ROOT/components/lsteamclient-compat/status_report.c" \
    -- "${common_flags[@]}" -I"$ROOT/components/shared" || ok=0
  if [[ "$ok" == 1 ]]; then pass "clang-tidy"; else fail "clang-tidy" "clang-tidy reported issues"; fi
}

check_dylib_exports() {
  local lib_dir="$ROOT/dist/gluon/lib"
  if [[ ! -f "$lib_dir/libgluon_enabler.dylib" ]]; then
    printf 'SKIP dylib-exports — dist/gluon/lib not built\n'
    return
  fi
  local e_syms g_syms s_syms
  e_syms="$(nm -gU "$lib_dir/libgluon_enabler.dylib")"
  g_syms="$(nm -gU "$lib_dir/libgluon_overlay_glfix.dylib")"
  s_syms="$(nm -gU "$lib_dir/libgluon_overlay_shim.dylib" | awk '{print $NF}' | LC_ALL=C sort | tr '\n' ' ')"
  if [[ -n "$e_syms" ]]; then
    fail "dylib-exports" "libgluon_enabler.dylib exports symbols: $e_syms"
  elif [[ -n "$g_syms" ]]; then
    fail "dylib-exports" "libgluon_overlay_glfix.dylib exports symbols: $g_syms"
  elif [[ "$s_syms" != "_gluon_overlay_shim_install _gluon_overlay_shim_set_active " ]]; then
    fail "dylib-exports" "libgluon_overlay_shim.dylib unexpected exports: $s_syms"
  else
    pass "dylib-exports"
  fi
}

check_swiftlint() {
  if ! command -v swiftlint >/dev/null 2>&1; then
    skip_or_fail "swiftlint" "swiftlint not installed"
    return
  fi
  if (cd "$ROOT" && swiftlint lint --strict --config .swiftlint.yml); then
    pass "swiftlint"
  else
    fail "swiftlint" "swiftlint reported issues"
  fi
}

check_repo_rules() {
  local hits
  # 1. No hard-coded Steam build IDs outside anchors/, tests, docs, SteamCompatibility.swift, SteamSetup.swift.
  hits="$(grep -rnE '1[7-9][0-9]{8}' "$ROOT/components" "$ROOT/scripts" \
    --exclude-dir=anchors --exclude-dir=Tests --exclude-dir=tests --exclude-dir=.build \
    --exclude='SteamCompatibility.swift' --exclude='SteamSetup.swift' \
    --exclude='SnapshotScenes.swift' --exclude='package-app.sh' || true)"
  if [[ -n "$hits" ]]; then
    fail "no-hardcoded-build-id" "$hits"
  else
    pass "no-hardcoded-build-id"
  fi

  # 2. SteamCompatibility.fallbackValidatedSteamBuild must match latest anchor JSON.
  local latest_anchor swift_build
  latest_anchor="$(find "$ROOT/components/enabler/anchors" -maxdepth 1 -name '*.json' -exec basename {} .json \; | LC_ALL=C sort | tail -n1)"
  swift_build="$(sed -n 's/.*fallbackValidatedSteamBuild = "\([0-9]*\)".*/\1/p' "$ROOT/components/app/Sources/GluonCore/Domain/SteamCompatibility.swift")"
  if [[ -z "$latest_anchor" || "$latest_anchor" != "$swift_build" ]]; then
    fail "validated-build-sync" "anchor=$latest_anchor swift=$swift_build"
  else
    pass "validated-build-sync ($latest_anchor)"
  fi

  # 3. No hex struct offsets in components/enabler/features/feat_*.c.
  hits="$(grep -rnE '0x[0-9a-fA-F]{2,}' "$ROOT"/components/enabler/features/feat_*.c || true)"
  if [[ -n "$hits" ]]; then
    fail "no-hex-offsets-in-features" "$hits"
  else
    pass "no-hex-offsets-in-features"
  fi

  # 4. No mktemp under /tmp in scripts/.
  hits="$(grep -rnE 'mktemp[[:space:]].*/tmp' "$ROOT/scripts" --exclude='lint.sh' || true)"
  if [[ -n "$hits" ]]; then
    fail "no-mktemp-tmp" "$hits"
  else
    pass "no-mktemp-tmp"
  fi

  # 5. No NotProton references outside allowlisted legacy cleanup files.
  hits="$(grep -rni 'notproton' "$ROOT/components" "$ROOT/scripts" "$ROOT/patches" "$ROOT/.github" \
    --exclude-dir=.build --exclude='Paths.swift' --exclude='SteamSetup.swift' \
    --exclude='SetupTests.swift' --exclude='PathsTests.swift' --exclude='lint.sh' || true)"
  if [[ -n "$hits" ]]; then
    fail "no-notproton-refs" "$hits"
  else
    pass "no-notproton-refs"
  fi
}

main() {
  cd "$ROOT"
  check_commits
  check_proprietary_and_naming
  check_shell
  check_localization
  check_c_tidy
  check_dylib_exports
  check_swiftlint
  check_repo_rules
  exit "$FAILED"
}

main
