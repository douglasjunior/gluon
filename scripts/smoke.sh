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
VARIANT="$(cat "$DIST/share/gluon/variant" 2>/dev/null || echo cx)"
readonly VARIANT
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
  tmp="$(mktemp /tmp/gluon-smoke.XXXXXX)"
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
gluon() {
  GLUON_D3D9="$1" GLUON_D3D11="$2" GLUON_D3D12="$3" STEAM_COMPAT_DATA_PATH="$PFX" \
    WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}" "$DIST/gluon" run "${@:4}"
}

# The *_skip helpers print the reason a check cannot run, or nothing when it can.
gptk_skip() {
  local d
  for d in "${GLUON_GPTK_DIR:-}" "$DIST/lib/gptk" "$HOME/Library/Application Support/gluon/gptk"; do
    if [[ -n "$d" && -d "$d" ]]; then
      echo ""
      return
    fi
  done
  echo 'GPTK not imported (see scripts/import-gptk.sh)'
}

d3dmetal_skip() {
  if [[ "$VARIANT" == upstream ]]; then
    echo "unsupported on the upstream Wine 11 variant (needs the CodeWeavers %gs model)"
  else
    gptk_skip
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

main() {
  if [[ ! -x "$DIST/bin/wine" ]]; then
    echo "$DIST not built; run ./scripts/build.sh [--wine=upstream]"
    exit 1
  fi
  mkdir -p "$PFX"
  export WINEDEBUG=-all

  run_check "wine cmd /c ver" 1 "" gluon wined3d wined3d wined3d cmd /c ver
  run_check "D3D11 via DXMT" 1 "$(has lib/dxmt 'DXMT not staged')" gluon dxvk dxmt vkd3d "$SAMPLES/d3d11_test.exe"
  run_check "D3D9 via DXVK+Vulkan" 0 "$(vk_skip)" gluon dxvk dxvk vkd3d "$SAMPLES/d3d9_test.exe"
  run_check "D3D11 via DXVK+Vulkan" 0 "$(vk_skip)" gluon dxvk dxvk vkd3d "$SAMPLES/d3d11_test.exe"
  run_check "D3D12 via vkd3d-proton" 0 "$(vk_skip)" gluon dxvk dxmt vkd3d "$SAMPLES/d3d12_test.exe"
  run_check "D3D12 via D3DMetal" 0 "$(d3dmetal_skip)" gluon dxvk d3dmetal d3dmetal "$SAMPLES/d3d12_test.exe"

  exit "$required_failed"
}

main "$@"
