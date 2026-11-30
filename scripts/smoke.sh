#!/bin/bash
# Gluon smoke test. Prints PASS/FAIL/SKIP per item. Exit code 1 only if a required item fails.
# Usage: ./scripts/smoke.sh   (GLUON_DIST=dist/gluon-wine11 ./scripts/smoke.sh tests the upstream Wine 11 variant)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="${GLUON_DIST:-$ROOT/dist/gluon}"
case "$DIST" in /*) ;; *) DIST="$ROOT/$DIST" ;; esac
VARIANT="$(cat "$DIST/share/gluon/variant" 2>/dev/null || echo cx)"
SAMPLES="$ROOT/tests/samples/bin"
PFX="$ROOT/build/smoke-prefix"
[ "$(basename "$DIST")" = gluon ] || PFX="$ROOT/build/smoke-prefix-$(basename "$DIST")"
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

[ -x "$DIST/bin/wine" ] || { echo "$DIST not built; run ./scripts/build.sh [--wine=upstream]"; exit 1; }
mkdir -p "$PFX"
export WINEDEBUG=-all

d3dmetal_skip() { [ "$VARIANT" = upstream ] && echo "unsupported on the upstream Wine 11 variant (needs the CodeWeavers %gs model)" || gptk_skip; }
gptk_skip() { for d in "${GLUON_GPTK_DIR:-}" "$DIST/lib/gptk" "$HOME/Library/Application Support/gluon/gptk"; do [ -n "$d" ] && [ -d "$d" ] && { echo ""; return; }; done; echo 'GPTK not imported (see scripts/import-gptk.sh)'; }
has() { [ -e "$DIST/$1" ] && echo "" || echo "$2"; }
# Vulkan driver: KosmicKrisp ICD or MoltenVK (winevulkan loads lib/libMoltenVK.dylib directly)
vk_skip() { { [ -e "$DIST/lib/vulkan/kosmickrisp_icd.json" ] || [ -e "$DIST/lib/libMoltenVK.dylib" ]; } && echo "" || echo "no Vulkan driver staged (KosmicKrisp/MoltenVK)"; }

run_check "wine cmd /c ver" 1 "" gluon wined3d wined3d wined3d cmd /c ver
run_check "D3D11 via DXMT" 1 "$(has lib/dxmt 'DXMT not staged')" gluon dxvk dxmt vkd3d "$SAMPLES/d3d11_test.exe"
run_check "D3D9 via DXVK+Vulkan" 0 "$(vk_skip)" gluon dxvk dxvk vkd3d "$SAMPLES/d3d9_test.exe"
run_check "D3D11 via DXVK+Vulkan" 0 "$(vk_skip)" gluon dxvk dxvk vkd3d "$SAMPLES/d3d11_test.exe"
run_check "D3D12 via vkd3d-proton" 0 "$(vk_skip)" gluon dxvk dxmt vkd3d "$SAMPLES/d3d12_test.exe"
run_check "D3D12 via D3DMetal" 0 "$(d3dmetal_skip)" gluon dxvk d3dmetal d3dmetal "$SAMPLES/d3d12_test.exe"

exit "$required_failed"
