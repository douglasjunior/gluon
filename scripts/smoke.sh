#!/bin/bash
# Gluon smoke test. Prints PASS/FAIL/SKIP per item. Exit code 1 only if a required item fails.
# Usage: ./scripts/smoke.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist/gluon"
SAMPLES="$ROOT/tests/samples/bin"
PFX="$ROOT/build/smoke-prefix"
required_failed=0

report() { printf '%-4s %s%s\n' "$1" "$2" "${3:+ — $3}"; }

# run_check <name> <required:0|1> <skip-reason-or-empty> <command...>
run_check() {
  local name="$1" req="$2" skip="$3"; shift 3
  if [ -n "$skip" ]; then report SKIP "$name" "$skip"; return; fi
  local tmp; tmp="$(mktemp /tmp/gluon-smoke.XXXXXX)"
  if "$@" >"$tmp" 2>&1; then
    report PASS "$name"
  else
    report FAIL "$name" "$(tail -n 1 "$tmp")"
    [ "$req" = 1 ] && required_failed=1
  fi
  rm -f "$tmp"
}

gluon() { GLUON_D3D9="$1" GLUON_D3D11="$2" GLUON_D3D12="$3" STEAM_COMPAT_DATA_PATH="$PFX" \
          WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}" "$DIST/gluon" run "${@:4}"; }

[ -x "$DIST/bin/wine" ] || { echo "dist/gluon not built; run ./scripts/build.sh"; exit 1; }
mkdir -p "$PFX"
export WINEDEBUG=-all

has() { [ -e "$DIST/$1" ] && echo "" || echo "$2"; }

run_check "wine cmd /c ver" 1 "" gluon wined3d wined3d wined3d cmd /c ver
run_check "D3D11 via DXMT" 1 "$(has lib/dxmt 'DXMT not staged')" gluon dxvk dxmt vkd3d "$SAMPLES/d3d11_test.exe"
run_check "D3D9 via DXVK+KosmicKrisp" 0 "$(has lib/vulkan/kosmickrisp_icd.json 'KosmicKrisp not staged')" gluon dxvk dxvk vkd3d "$SAMPLES/d3d9_test.exe"
run_check "D3D11 via DXVK+KosmicKrisp" 0 "$(has lib/vulkan/kosmickrisp_icd.json 'KosmicKrisp not staged')" gluon dxvk dxvk vkd3d "$SAMPLES/d3d11_test.exe"
run_check "D3D12 via vkd3d-proton" 0 "$(has lib/vulkan/kosmickrisp_icd.json 'KosmicKrisp not staged')" gluon dxvk dxmt vkd3d "$SAMPLES/d3d12_test.exe"
run_check "D3D12 via D3DMetal" 0 "$(has lib/gptk 'GPTK not imported (see scripts/import-gptk.sh)')" gluon dxvk d3dmetal d3dmetal "$SAMPLES/d3d12_test.exe"

exit "$required_failed"
