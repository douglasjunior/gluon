#!/bin/bash
# Gluon smoke test. Prints PASS/FAIL/SKIP per item. Exit code 1 only if a required item fails.
#
# Usage: ./scripts/smoke.sh   (GLUON_DIST=dist/gluon-wine11 ./scripts/smoke.sh tests the upstream Wine 11 variant)
#
# No `set -e` on purpose: a failing check must be reported and the run must go on with the next one.
set -uo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

DIST="$(absolute_path "${GLUON_DIST:-$ROOT/dist/gluon}" "$ROOT")"
readonly DIST
readonly SAMPLES="$ROOT/tests/samples/bin"
if [[ "$(basename "$DIST")" == gluon ]]; then
  PFX="$ROOT/build/smoke-prefix"
else
  PFX="$ROOT/build/smoke-prefix-$(basename "$DIST")"
fi
readonly PFX
required_failed=0

report() { printf '%-4s %s%s\n' "$1" "$2" "${3:+ — $3}"; }

# run_check <name> <required:0|1> <skip-reason-or-empty> <command...>
run_check() {
  local name="$1" required="$2" skip="$3" tmp
  shift 3
  if [[ -n "$skip" ]]; then
    report SKIP "$name" "$skip"
    return
  fi
  mkdir -p "$ROOT/build"
  tmp="$(mktemp "${TMPDIR:-$ROOT/build}/gluon-smoke.XXXXXX")"
  if "$@" >"$tmp" 2>&1; then
    report PASS "$name"
  else
    report FAIL "$name" "$(tail -n 1 "$tmp")"
    if [[ "$required" == 1 ]]; then
      required_failed=1
    fi
  fi
  rm -f "$tmp"
}

# gluon <d3d9 backend> <d3d11 backend> <d3d12 backend> <arguments of `gluon run`...>
# winedbg is disabled so that a sample that crashes fails the check instead of waiting on Wine's crash dialog.
gluon() {
  GLUON_D3D9="$1" GLUON_D3D11="$2" GLUON_D3D12="$3" STEAM_COMPAT_DATA_PATH="$PFX" \
    WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}" "$DIST/gluon" run "${@:4}"
}

# The *_skip helpers print the reason a check cannot run, or nothing when it can.
# D3DMetal needs the imported toolkit and the CodeWeavers variant; the launcher's own dry run says whether it
# would use it, so this script does not repeat its rules.
d3dmetal_skip() {
  local resolved
  resolved="$(GLUON_DRY_RUN=1 GLUON_D3D12=d3dmetal STEAM_COMPAT_DATA_PATH="$PFX" "$DIST/gluon" run /usr/bin/true 2>&1 |
    sed -n 's/^GLUON_RESOLVED=//p')"
  if [[ -z "$resolved" ]]; then
    echo "the launcher's dry run failed (run: GLUON_DRY_RUN=1 $DIST/gluon run /usr/bin/true)"
  elif [[ "$resolved" != *,d3dmetal ]]; then
    echo "the launcher would not use D3DMetal (GPTK not imported, or the Wine 11 variant)"
  fi
}

# has <path under dist> <skip reason>
has() {
  if [[ -e "$DIST/$1" ]]; then echo ""; else echo "$2"; fi
}

# Vulkan driver: KosmicKrisp ICD or MoltenVK (winevulkan loads lib/libMoltenVK.dylib directly).
vk_skip() {
  if [[ -e "$DIST/lib/vulkan/kosmickrisp_icd.json" || -e "$DIST/lib/libMoltenVK.dylib" ]]; then
    echo ""
  else
    echo "no Vulkan driver staged (KosmicKrisp/MoltenVK)"
  fi
}

# Rosetta translates x87 floating point far more slowly than SSE, so 32-bit Windows code built for x87 can fall
# behind real time (FAudio's mixer did, and games crackled). xaudio2_7.dll stands for all of Wine's 32-bit PE code:
# it is built with the same flags and is mostly float math, so an x87 build shows no scalar SSE at all.
check_pe_sse_math() {
  local dll="$DIST/lib/wine/i386-windows/xaudio2_7.dll" sse
  [[ -f "$dll" ]] || { echo "$dll missing"; return 1; }
  sse="$(i686-w64-mingw32-objdump -d "$dll" | grep -c -E '[[:space:]](mulss|addss|subss|movss)[[:space:]]' || true)"
  [[ "$sse" -gt 0 ]] || { echo "no scalar SSE instructions in i386 xaudio2_7.dll (built for x87)"; return 1; }
}

check_missing_interface() {
  local status_tmp stderr_tmp rc=0 stderr_count json_count
  mkdir -p "$ROOT/build"
  status_tmp="$(mktemp "${TMPDIR:-$ROOT/build}/gluon-smoke-status.XXXXXX")"
  stderr_tmp="$(mktemp "${TMPDIR:-$ROOT/build}/gluon-smoke-stderr.XXXXXX")"
  rm -f "$status_tmp"
  if ! SteamAppId=12345 GLUON_STEAM_STATUS_FILE="$status_tmp" \
      gluon wined3d wined3d wined3d "$SAMPLES/steam_missing_iface_test.exe" >"$stderr_tmp" 2>&1; then
    tail -n 5 "$stderr_tmp"
    rc=1
  fi
  stderr_count="$(grep -c '^gluon: steam: missing interface SteamGluonMissingTest999 (appid 12345)$' "$stderr_tmp" || true)"
  json_count="$(wc -l <"$status_tmp" 2>/dev/null | tr -d ' ' || echo 0)"
  if [[ "$rc" == 0 && "$stderr_count" != 1 ]]; then
    echo "expected 1 stderr missing-interface line, got $stderr_count"
    rc=1
  fi
  if [[ "$rc" == 0 && "$json_count" != 1 ]]; then
    echo "expected 1 JSONL line in status file, got $json_count"
    rc=1
  fi
  if [[ "$rc" == 0 ]] && ! jq -e '.source == "lsteamclient" and .event == "missing_interface" and .interface == "SteamGluonMissingTest999" and .appid == "12345" and (.time | length > 0)' "$status_tmp" >/dev/null 2>&1; then
    echo "unexpected JSONL payload: $(cat "$status_tmp" 2>/dev/null || true)"
    rc=1
  fi
  rm -f "$status_tmp" "$stderr_tmp"
  return "$rc"
}

# Steam passes its overlay libraries to `gluon waitforexitandrun`, and the game must get them in its own process
# whether or not it uses Steamworks, and nothing else may (wineserver, services, the bridge). Stand-ins for Valve's
# overlay and Gluon's shim write a line naming the process each time they load or install; the launcher, the bridge
# and Wine's promotion of the game's DYLD_INSERT_LIBRARIES are the real ones.
# check_overlay_loading <sample exe> [VAR=value...]
check_overlay_loading() {
  local sample="$1" out="$ROOT/build/smoke-overlay" marker rc=0 pids loads
  shift
  marker="$out/marker"
  rm -rf "$out"
  mkdir -p "$out/support"
  make -s -C "$ROOT/components/overlay-loader" standins ARCH=x86_64 BUILD_DIR="$out/bin" || return 1
  env "$@" GLUON_STANDIN_MARKER="$marker" GLUON_APP_SUPPORT="$out/support" GLUON_LOG_FILE="$out/last-run.log" \
    STEAM_DYLD_INSERT_LIBRARIES="$out/bin/standin_overlay.dylib" GLUON_OVERLAY_SHIM="$out/bin/standin_shim.dylib" \
    GLUON_OVERLAY_GLFIX=0 GLUON_D3D9=wined3d GLUON_D3D11=wined3d GLUON_D3D12=wined3d STEAM_COMPAT_DATA_PATH="$PFX" \
    WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}" "$DIST/gluon" waitforexitandrun "$sample" || rc=1
  [[ -f "$marker" ]] || { echo "no overlay library was loaded in any process"; return 1; }
  if grep -q 'program=wineserver' "$marker"; then
    echo "the overlay was loaded into wineserver"
    rc=1
  fi
  pids="$(sed -n 's/.* pid=\([0-9]*\) .*/\1/p' "$marker" | sort -u | wc -l | tr -d ' ')"
  [[ "$pids" == 1 ]] || { echo "the overlay was loaded in $pids processes, expected only the game"; rc=1; }
  for event in 'overlay loaded' 'shim loaded' 'shim installed'; do
    loads="$(grep -c "^$event " "$marker" || true)"
    [[ "$loads" == 1 ]] || { echo "'$event' happened $loads times, expected once"; rc=1; }
  done
  return "$rc"
}

# Wine Mono's own C# compiler builds tests/samples/managed_test.cs, then Wine runs the result: a managed executable
# starts only if mscoree finds the shared Wine Mono (a missing one fails with "mscoree.dll not found" or, with
# mscoree enabled, an installer prompt that never returns).
check_managed_exe() {
  local mono printed out="$ROOT/build/smoke-managed"
  mono="$DIST/share/wine/mono/wine-mono-$("$ROOT/scripts/deps.sh" get wine-mono version)"
  [[ -f "$mono/lib/mono/4.5/mcs.exe" ]] || { echo "Wine Mono is not staged in $mono"; return 1; }
  rm -rf "$out"
  mkdir -p "$out"
  gluon wined3d wined3d wined3d "$mono/lib/mono/4.5/mcs.exe" "-out:Z:$out/managed_test.exe" \
    "Z:$ROOT/tests/samples/managed_test.cs" || return 1
  printed="$(gluon wined3d wined3d wined3d "$out/managed_test.exe")" || return 1
  [[ "${printed//$'\r'/}" == *"gluon-managed-ok 4"* ]] || { echo "the managed sample printed: $printed"; return 1; }
}

main() {
  if [[ ! -x "$DIST/bin/wine" ]]; then
    echo "$DIST not built; run ./scripts/build.sh [--wine=upstream]"
    exit 1
  fi
  mkdir -p "$PFX"
  export WINEDEBUG=-all

  run_check "wine cmd /c ver" 1 "" \
    gluon wined3d wined3d wined3d cmd /c ver
  run_check "Win32 dialogs have a size (FreeType and fonts)" 1 "" \
    gluon wined3d wined3d wined3d "$SAMPLES/text_metrics_test.exe"
  run_check "D3D11 via DXMT" 1 "$(has lib/dxmt 'DXMT not staged')" \
    gluon dxvk dxmt vkd3d "$SAMPLES/d3d11_test.exe"
  run_check "D3D9 via DXVK+Vulkan" 0 "$(vk_skip)" \
    gluon dxvk dxvk vkd3d "$SAMPLES/d3d9_test.exe"
  run_check "D3D11 via DXVK+Vulkan" 0 "$(vk_skip)" \
    gluon dxvk dxvk vkd3d "$SAMPLES/d3d11_test.exe"
  run_check "D3D12 via vkd3d-proton" 0 "$(vk_skip)" \
    gluon dxvk dxmt vkd3d "$SAMPLES/d3d12_test.exe"
  run_check "D3D12 via D3DMetal" 0 "$(d3dmetal_skip)" \
    gluon dxvk d3dmetal d3dmetal "$SAMPLES/d3d12_test.exe"
  if check_pe_sse_math_out="$(check_pe_sse_math 2>&1)"; then
    report PASS "32-bit Windows code uses SSE math"
  else
    report FAIL "32-bit Windows code uses SSE math" "$(tail -n 1 <<< "$check_pe_sse_math_out")"
    required_failed=1
  fi
  if check_managed_exe_out="$(check_managed_exe 2>&1)"; then
    report PASS "Wine Mono runs a .NET exe"
  else
    report FAIL "Wine Mono runs a .NET exe" "$(tail -n 1 <<< "$check_managed_exe_out")"
    required_failed=1
  fi
  if check_missing_interface_out="$(check_missing_interface 2>&1)"; then
    report PASS "lsteamclient missing-interface report"
  else
    report FAIL "lsteamclient missing-interface report" "$(tail -n 1 <<< "$check_missing_interface_out")"
    required_failed=1
  fi
  if check_overlay_plain_out="$(check_overlay_loading "$SAMPLES/text_metrics_test.exe" 2>&1)"; then
    report PASS "Steam overlay loads in a game without Steamworks"
  else
    report FAIL "Steam overlay loads in a game without Steamworks" "$(tail -n 1 <<< "$check_overlay_plain_out")"
    required_failed=1
  fi
  if check_overlay_steam_out="$(check_overlay_loading "$SAMPLES/steam_missing_iface_test.exe" \
      SteamAppId=12345 GLUON_STEAM_STATUS_FILE="$ROOT/build/smoke-overlay-status" 2>&1)"; then
    report PASS "Steam overlay loads once in a game with Steamworks"
  else
    report FAIL "Steam overlay loads once in a game with Steamworks" "$(tail -n 1 <<< "$check_overlay_steam_out")"
    required_failed=1
  fi
  local component out
  for component in enabler overlay-shim overlay-loader steam-shim; do
    if out="$(make -C "$ROOT/components/$component" test 2>&1)"; then
      report PASS "$component unit tests"
    else
      # The test runner prints "FAIL <test> (file:line)"; make's own error line comes after it.
      report FAIL "$component unit tests" "$(grep -m1 '^FAIL' <<< "$out" || tail -n 1 <<< "$out")"
      required_failed=1
    fi
  done
  run_check "repo lint" 1 "" "$ROOT/scripts/lint.sh" --no-commits

  exit "$required_failed"
}

main "$@"
