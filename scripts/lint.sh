#!/bin/bash
# Repository lint and design-rule guardrails.
# Usage: ./scripts/lint.sh [--strict] [--no-commits] [--commits-only] [--help]
#   --strict        fail if optional linters (clang-tidy, swiftlint, shellcheck) are not available (used in CI).
#   --no-commits    skip Conventional Commit subject checks (used by smoke.sh).
#   --commits-only  run only the Conventional Commit / PR title check (used by PR title CI).
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

STRICT=0
CHECK_COMMITS=1
COMMITS_ONLY=0
[[ "${CI:-}" != "true" ]] || STRICT=1
FAILED=0

usage() {
  comment_block <<'EOF'
Repository lint and design-rule guardrails.

Usage: ./scripts/lint.sh [--strict] [--no-commits] [--commits-only] [--help]
  --strict        fail if clang-tidy, swiftlint or shellcheck is absent (default in CI)
  --no-commits    skip commit-subject check (used by smoke.sh)
  --commits-only  run only the commit-subject / PR title check
EOF
}

for arg in "$@"; do
  case "$arg" in
    --strict) STRICT=1 ;;
    --no-commits) CHECK_COMMITS=0 ;;
    --commits-only) COMMITS_ONLY=1 ;;
    -h | --help) usage; exit 0 ;;
    *) unknown_argument "$arg" ;;
  esac
done

LINT_TOOLS_DIR="${GLUON_LINT_TOOLS_DIR:-$ROOT/build/lint-tools}"
LINT_TOOL_BIN=""
LINT_TOOL_REASON=""

ensure_lint_tool() {
  local tool="$1"
  LINT_TOOL_BIN=""
  LINT_TOOL_REASON=""
  if [[ -x "$LINT_TOOLS_DIR/bin/$tool" ]]; then
    LINT_TOOL_BIN="$LINT_TOOLS_DIR/bin/$tool"
    return 0
  fi
  if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
    LINT_TOOL_REASON="$tool pinned binary is only published for macOS arm64"
    return 1
  fi
  local fetch_out=""
  if fetch_out="$("$ROOT/scripts/fetch-lint-tools.sh" "$LINT_TOOLS_DIR" "$tool" 2>&1)" &&
     [[ -x "$LINT_TOOLS_DIR/bin/$tool" ]]; then
    LINT_TOOL_BIN="$LINT_TOOLS_DIR/bin/$tool"
    return 0
  fi
  LINT_TOOL_REASON="$tool unavailable (pinned fetch failed: ${fetch_out##*$'\n'})"
  return 1
}

pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s — %s\n' "$1" "$2" >&2; FAILED=1; }
skip_or_fail() {
  if [[ "$STRICT" == 1 ]]; then
    fail "$1" "$2 (required in strict/CI mode)"
  else
    printf 'SKIP %s — %s\n' "$1" "$2"
  fi
}

validate_commit_subject() {
  local msg="$1" max_len="$2" bad=0
  if [[ "${#msg}" -gt "$max_len" ]]; then
    fail "commit-length" "subject > $max_len chars (${#msg}): $msg"
    bad=1
  fi
  if ! grep -Eq '^(feat|fix|docs|build|test|refactor|chore|ci)(\([a-z0-9_-]+\))?: [a-z0-9].*[^.]$' <<< "$msg"; then
    fail "commit-format" "not Conventional Commit: $msg"
    bad=1
  fi
  return "$bad"
}

check_commits() {
  [[ "$CHECK_COMMITS" == 1 ]] || return 0
  if [[ -n "${GLUON_LINT_PR_TITLE:-}" ]]; then
    local max_len=72
    if [[ -n "${GLUON_LINT_PR_NUMBER:-}" ]]; then
      local suffix=" (#${GLUON_LINT_PR_NUMBER})"
      max_len=$((72 - ${#suffix}))
    fi
    if validate_commit_subject "$GLUON_LINT_PR_TITLE" "$max_len"; then
      pass "commit-subjects (PR title, max ${max_len} chars)"
    fi
    return 0
  fi

  local range="${GLUON_LINT_COMMIT_RANGE:-}"
  if [[ -z "$range" ]]; then
    if git -C "$ROOT" rev-parse --verify '@{u}' >/dev/null 2>&1; then
      if [[ "$(git -C "$ROOT" rev-list --count '@{u}..HEAD' 2>/dev/null || echo 0)" -gt 0 ]]; then
        range='@{u}..HEAD'
      else
        pass "commit-subjects (no unpushed commits)"
        return 0
      fi
    else
      local base="" candidate mb=""
      for candidate in origin/main main; do
        if git -C "$ROOT" rev-parse --verify "$candidate" >/dev/null 2>&1; then
          base="$candidate"
          break
        fi
      done
      if [[ -n "$base" ]]; then
        mb="$(git -C "$ROOT" merge-base "$base" HEAD 2>/dev/null || true)"
      fi
      if [[ -n "$mb" && "$mb" != "$(git -C "$ROOT" rev-parse HEAD)" ]]; then
        range="${mb}..HEAD"
      else
        range='HEAD~1..HEAD'
      fi
    fi
  fi
  local log_out
  if ! log_out="$(git -C "$ROOT" log --no-merges --format=%s "$range" 2>&1)"; then
    fail "commit-subjects" "invalid git range '$range': $log_out"
    return 0
  fi
  local bad=0 msg
  while IFS= read -r msg; do
    [[ -n "$msg" ]] || continue
    validate_commit_subject "$msg" 72 || bad=1
  done <<< "$log_out"
  [[ "$bad" == 1 ]] || pass "commit-subjects ($range)"
}

check_proprietary_and_naming() {
  local tracked
  tracked="$(git -C "$ROOT" ls-files)"
  if grep -Eqi 'd3dmetal|crossover|\.(dylib|dll|exe|dmg|so|a)$' <<< "$tracked"; then
    fail "proprietary-binaries" "disallowed reference or tracked binary in git index"
  else
    pass "proprietary-binaries"
  fi

  local bad_names bad_vdf bad_dylibs=""
  bad_names="$(find "$ROOT/manifests" -maxdepth 1 -type f -exec basename {} \; | grep -Ei 'proton|steam|mac|apple' || true)"
  bad_vdf="$(grep -Eni '"display_name"[[:space:]]+"[^"]*(proton|steam|mac|apple)' "$ROOT"/manifests/*.vdf || true)"
  if [[ -d "$ROOT/dist/gluon/lib" ]]; then
    bad_dylibs="$(find "$ROOT/dist/gluon/lib" -maxdepth 1 -name 'libgluon_*.dylib' -exec basename {} \; | grep -Ei 'proton|steam|mac|apple' || true)"
  fi
  if [[ -n "$bad_names" || -n "$bad_vdf" || -n "$bad_dylibs" ]]; then
    fail "artifact-naming" "disallowed word in artifact name(s): ${bad_names}${bad_vdf}${bad_dylibs}"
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

  if ensure_lint_tool shellcheck; then
    if "$LINT_TOOL_BIN" -x -P SCRIPTDIR "$ROOT"/scripts/*.sh "$ROOT"/components/app/build-app.sh &&
       "$LINT_TOOL_BIN" -x -P SCRIPTDIR -e SC2034 "$ROOT"/scripts/lib/*.sh; then
      pass "shellcheck"
    else
      fail "shellcheck" "shellcheck reported issues"
    fi
  else
    skip_or_fail "shellcheck" "$LINT_TOOL_REASON"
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
  if ! ensure_lint_tool clang-tidy; then
    skip_or_fail "clang-tidy" "$LINT_TOOL_REASON"
    return
  fi
  local tidy="$LINT_TOOL_BIN"
  local sdk
  sdk="$(xcrun --show-sdk-path 2>/dev/null || true)"
  local common_flags=(-std=c11 ${sdk:+-isysroot "$sdk"})
  local objc_flags=(-x objective-c -fobjc-arc -mmacosx-version-min=15.0 ${sdk:+-isysroot "$sdk"})
  local header_filter="^$ROOT/components/"
  local wine_inc=()
  if [[ -d "$ROOT/third_party/wine-cx/include" && -d "$ROOT/build/wine-cx/include" ]]; then
    wine_inc=(-I"$ROOT/build/wine-cx/include" -I"$ROOT/third_party/wine-cx/include")
  else
    wine_inc=(-I"$ROOT/scripts/lib/tidy-stubs/wine")
  fi
  local ok=1
  "$tidy" --header-filter="$header_filter" "$ROOT"/components/enabler/core/*.c "$ROOT"/components/enabler/locator/*.c \
    "$ROOT"/components/enabler/features/*.c "$ROOT"/components/enabler/tools/*.c \
    -- "${common_flags[@]}" -I"$ROOT/components/enabler" -I"$ROOT/components/shared" \
    -I"$ROOT/third_party/dobby/include" || ok=0
  "$tidy" --header-filter="$header_filter" "$ROOT"/components/overlay-shim/*.c \
    -- "${common_flags[@]}" -I"$ROOT/components/overlay-shim" || ok=0
  "$tidy" --header-filter="$header_filter" "$ROOT"/components/overlay-shim/*.m \
    -- "${objc_flags[@]}" -I"$ROOT/components/overlay-shim" || ok=0
  "$tidy" --header-filter="$header_filter" "$ROOT/components/overlay-glfix/overlay_glfix.c" \
    -- "${common_flags[@]}" || ok=0
  "$tidy" --header-filter="$header_filter" "$ROOT/components/lsteamclient-compat/status_report.c" \
    -- "${common_flags[@]}" -I"$ROOT/components/shared" || ok=0
  "$tidy" --header-filter="$header_filter" "$ROOT/components/lsteamclient-compat/compat.c" \
    -- "${common_flags[@]}" "${wine_inc[@]}" || ok=0
  "$tidy" --header-filter="$header_filter" "$ROOT/components/steam-shim/gluon_bridge.c" \
    -- "${common_flags[@]}" -I"$ROOT/scripts/lib/tidy-stubs/win32" || ok=0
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
  if ! ensure_lint_tool swiftlint; then
    skip_or_fail "swiftlint" "$LINT_TOOL_REASON"
    return
  fi
  if (cd "$ROOT" && "$LINT_TOOL_BIN" lint --strict --config .swiftlint.yml); then
    pass "swiftlint"
  else
    fail "swiftlint" "swiftlint reported issues"
  fi
}

check_repo_rules() {
  local hits anchor_ids="" id
  # 1. No hard-coded shipped anchor Steam build IDs outside anchors/ and tests/.
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    anchor_ids="${anchor_ids:+${anchor_ids}|}$id"
  done < <(find "$ROOT/components/enabler/anchors" -maxdepth 1 -name '*.json' -exec basename {} .json \; | LC_ALL=C sort)
  if [[ -n "$anchor_ids" ]]; then
    hits="$(grep -rnE "$anchor_ids" "$ROOT/components" "$ROOT/scripts" \
      --exclude-dir=anchors --exclude-dir=Tests --exclude-dir=tests --exclude-dir=.build || true)"
    if [[ -n "$hits" ]]; then
      fail "no-hardcoded-build-id" "$hits"
    else
      pass "no-hardcoded-build-id"
    fi
  fi

  # 2. No hex offsets/immediates in enabler features, anchor_db, steamclient_locate, overlay-shim,
  # or lsteamclient patches. macho_scan.c is excluded because its hex literals are architectural ARM64
  # instruction bitmasks/opcodes, never per-build Steam struct offsets.
  hits="$(grep -rnE '0x[0-9a-fA-F]{2,}' \
    "$ROOT"/components/enabler/features/*.c \
    "$ROOT/components/enabler/locator/anchor_db.c" \
    "$ROOT/components/enabler/locator/steamclient_locate.c" \
    "$ROOT"/components/overlay-shim/*.c \
    "$ROOT"/components/overlay-shim/*.m \
    "$ROOT"/patches/lsteamclient/*.patch || true)"
  if [[ -n "$hits" ]]; then
    fail "no-hex-offsets" "$hits"
  else
    pass "no-hex-offsets"
  fi

  # 3. No mktemp under /tmp in scripts/.
  hits="$(grep -rnE 'mktemp[[:space:]].*/tmp' "$ROOT/scripts" --exclude='lint.sh' || true)"
  if [[ -n "$hits" ]]; then
    fail "no-mktemp-tmp" "$hits"
  else
    pass "no-mktemp-tmp"
  fi

  # 4. No NotProton references outside SteamSetup legacy migration and its tests.
  hits="$(grep -rni 'notproton' "$ROOT/components" "$ROOT/scripts" "$ROOT/patches" "$ROOT/.github" \
    --exclude-dir=.build --exclude='SteamSetup.swift' --exclude='SetupTests.swift' --exclude='lint.sh' || true)"
  if [[ -n "$hits" ]]; then
    fail "no-notproton-refs" "$hits"
  else
    pass "no-notproton-refs"
  fi

  # 5. Swift Domain purity: no L(), FileManager, Data(contentsOf:), .write(to:), ProcessInfo,
  # or import GluonKit in Domain/, and at most one top-level type per Domain/*.swift file.
  hits="$(grep -rnE '\bL\(|FileManager|Data\(contentsOf:|\.write\(to:|ProcessInfo|import GluonKit' \
    "$ROOT/components/app/Sources/GluonCore/Domain" || true)"
  local f type_count multi_hits=""
  for f in "$ROOT"/components/app/Sources/GluonCore/Domain/*.swift; do
    type_count="$(grep -Ec '^(public |internal |private |fileprivate )?(final )?(struct|class|enum|protocol|actor)\b' "$f" || true)"
    if [[ "$type_count" -gt 1 ]]; then
      multi_hits="${multi_hits}${multi_hits:+$'\n'}$f ($type_count top-level types)"
    fi
  done
  if [[ -n "$hits" || -n "$multi_hits" ]]; then
    fail "domain-purity" "${hits}${hits:+$'\n'}${multi_hits}"
  else
    pass "domain-purity"
  fi

  # 6. Swift layer boundaries: System/ must not call Steam/; Model/ and Views/ must not use FileManager/ProcessInfo.
  hits="$(grep -rnE 'SteamLocator|SteamSetup|SteamControl|SteamLibrary' \
    "$ROOT/components/app/Sources/GluonCore/System" || true)"
  local ui_io
  ui_io="$(grep -rnE 'FileManager|ProcessInfo' \
    "$ROOT/components/app/Sources/Gluon/Model" "$ROOT/components/app/Sources/Gluon/Views" || true)"
  if [[ -n "$hits" || -n "$ui_io" ]]; then
    fail "layer-boundaries" "${hits}${hits:+$'\n'}${ui_io}"
  else
    pass "layer-boundaries"
  fi

  # 7. Single env var owner: "GLUON_*" literals only in EnvKey.swift, AppEnvKey.swift, and Usage.swift.
  hits="$(grep -rnE '"GLUON_[A-Z0-9_]+"' \
    "$ROOT/components/launcher/Sources" "$ROOT/components/app/Sources" \
    --exclude='EnvKey.swift' --exclude='AppEnvKey.swift' --exclude='Usage.swift' || true)"
  if [[ -n "$hits" ]]; then
    fail "no-scattered-env-keys" "$hits"
  else
    pass "no-scattered-env-keys"
  fi

  # 8. runtime-hash.sh INPUT_PATHS must all be covered by .github/workflows/runtime.yml on.push.paths.
  local wf_paths input_paths p covered pat missing_rt=""
  wf_paths="$(awk '/^    paths:/{in_p=1; next} in_p && /^      - /{sub(/^      - /,""); print; next} in_p{exit}' \
    "$ROOT/.github/workflows/runtime.yml")"
  input_paths="$(awk '/^readonly INPUT_PATHS="/{in_i=1; next} in_i && /^"$/{exit} in_i{print}' \
    "$ROOT/scripts/runtime-hash.sh")"
  for p in $input_paths; do
    covered=0
    while IFS= read -r pat; do
      [[ -n "$pat" ]] || continue
      if [[ "$p" == "$pat" || "${pat%/**}" == "$p" ]]; then
        covered=1
        break
      fi
      if [[ "$pat" == *'*'* ]]; then
        local regex
        regex="$(printf '%s' "$pat" | sed 's/\./\\./g; s/\*\*/.*/g; s/\*/[^\/]*/g')"
        if grep -Eq "^${regex}$" <<< "$p"; then
          covered=1
          break
        fi
      fi
    done <<< "$wf_paths"
    [[ "$covered" == 1 ]] || missing_rt="${missing_rt}${missing_rt:+ }$p"
  done
  if [[ -n "$missing_rt" ]]; then
    fail "runtime-inputs-sync" "missing from runtime.yml paths: $missing_rt"
  else
    pass "runtime-inputs-sync"
  fi
}

check_docs_wrap() {
  local diff_out=""
  diff_out="$(git -C "$ROOT" diff -U0 -- '*.md' 2>/dev/null || true)"
  diff_out="${diff_out}$(git -C "$ROOT" diff --cached -U0 -- '*.md' 2>/dev/null || true)"
  if [[ -z "$diff_out" ]] && git -C "$ROOT" rev-parse --verify '@{u}' >/dev/null 2>&1; then
    diff_out="$(git -C "$ROOT" diff -U0 '@{u}..HEAD' -- '*.md' 2>/dev/null || true)"
  fi
  if [[ -z "$diff_out" ]]; then
    pass "docs-wrap"
    return
  fi
  local line cur_file="" in_fence=0 bad=""
  while IFS= read -r line; do
    if [[ "$line" == '+++ b/'* ]]; then
      cur_file="${line#+++ b/}"
      in_fence=0
      continue
    fi
    [[ "$line" == '+'* && "$line" != '+++'* ]] || continue
    local body="${line#+}"
    if [[ "$body" == '```'* ]]; then
      in_fence=$((1 - in_fence))
      continue
    fi
    [[ "$in_fence" == 0 ]] || continue
    [[ "$body" != '|'* ]] || continue
    [[ "$body" != *'http://'* && "$body" != *'https://'* && "$body" != *']('* ]] || continue
    if [[ "${#body}" -gt 120 ]]; then
      bad="${bad}${bad:+$'\n'}${cur_file} (${#body} chars): ${body:0:80}..."
    fi
  done <<< "$diff_out"
  if [[ -n "$bad" ]]; then
    fail "docs-wrap" "added/changed prose line(s) > 120 chars:"$'\n'"$bad"
  else
    pass "docs-wrap"
  fi
}

main() {
  cd "$ROOT"
  check_commits
  if [[ "$COMMITS_ONLY" == 1 ]]; then
    exit "$FAILED"
  fi
  check_proprietary_and_naming
  check_shell
  check_localization
  check_c_tidy
  check_dylib_exports
  check_swiftlint
  check_repo_rules
  check_docs_wrap
  exit "$FAILED"
}

main
