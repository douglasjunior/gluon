#!/bin/bash
# Gluon smoke test. Prints PASS/FAIL/SKIP per item. Exit code 1 only if a required item fails.
#
# Usage: ./scripts/smoke.sh [--variant=cx|arm64]
#
# Runs the tool's launcher (dist/tool/gluon, scripts/build-tool.sh) on one runtime, dist/runtimes/<variant> (default
# cx), which it names to the launcher in GLUON_RUNTIME_ROOT. Setting GLUON_RUNTIME_ROOT tests another runtime
# directory, a staged or fetched one for example.
#
# No `set -e` on purpose: a failing check must be reported and the run must go on with the next one.
#
# The check_* functions are run by run_check, which shellcheck cannot follow.
# shellcheck disable=SC2329
set -uo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

for arg in "$@"; do
  case "$arg" in
    --variant=*) use_variant "${arg#--variant=}" ;;
    *) bad_usage "usage: ./scripts/smoke.sh [--variant=cx|arm64]" ;;
  esac
done
GLUON_RUNTIME_ROOT="$(absolute_path "${GLUON_RUNTIME_ROOT:-$DIST}" "$PWD")"
export GLUON_RUNTIME_ROOT
# The runtime under test, and its variant as its marker names it.
readonly RUNTIME="$GLUON_RUNTIME_ROOT"
RUNTIME_VARIANT="$(cat "$RUNTIME/share/gluon/variant" 2>/dev/null || true)"
readonly RUNTIME_VARIANT
readonly LAUNCHER="$TOOL_DIST/gluon"
readonly SAMPLES="$ROOT/tests/samples/bin"
readonly SAMPLE_MEDIA="$ROOT/tests/samples/media"
readonly PFX="$ROOT/build/smoke-prefix-$RUNTIME_VARIANT"
# A second prefix, created under DXMT's routing: wineboot copies the builtins it can find into a new prefix, so a
# prefix created under another routing would mask a DLL that DXMT's routing cannot reach.
readonly PFX_DXMT="$PFX-dxmt"
# A third one for the Steam client checks, which place stand-in files in it: it is removed when the run ends, however it
# ends, so that nothing of the stand-ins outlives the run.
readonly PFX_STEAMCLIENT="$PFX-steamclient"
readonly STEAMCLIENT_OUT="$ROOT/build/smoke-steamclient"
# A fourth for the game drive check, in a library of its own: the game drive is a link in the prefix, and the link is
# the point of the check.
readonly PFX_GAMEDRIVE="$PFX-gamedrive"
readonly GAMEDRIVE_OUT="$ROOT/build/smoke-gamedrive"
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

# gluon <verb> <compat data path> <d3d9 backend> <d3d11 backend> <d3d12 backend> <arguments of the verb...>
gluon() {
  local verb="$1" compat_data="$2"
  GLUON_D3D9="$3" GLUON_D3D11="$4" GLUON_D3D12="$5" STEAM_COMPAT_DATA_PATH="$compat_data" "$LAUNCHER" "$verb" "${@:6}"
}

# gluon_wined3d <arguments of `gluon run`...>: runs in the shared prefix with wined3d for every Direct3D version, which
# needs no graphics driver.
gluon_wined3d() {
  gluon run "$PFX" wined3d wined3d wined3d "$@"
}

# windows_path <path>: the Windows path of a Mac path, through Wine's Z: drive.
windows_path() {
  printf 'Z:%s\n' "${1//\//\\}"
}

# with_timeout <seconds> <compat data path> <command...>: runs the command (a function or a program) and, when it is
# still running after the time, kills the Wine processes of that compat data path and returns 124. macOS has no
# timeout command.
with_timeout() {
  local seconds="$1" compat_data="$2" pid watchdog status timed_out second
  shift 2
  timed_out="$(mktemp "${TMPDIR:-$ROOT/build}/gluon-smoke-timeout.XXXXXX")"
  rm -f "$timed_out"
  "$@" &
  pid=$!
  (
    for ((second = 0; second < seconds; second++)); do
      kill -0 "$pid" 2>/dev/null || exit 0
      sleep 1
    done
    touch "$timed_out"
    WINEPREFIX="$compat_data/pfx" "$RUNTIME/bin/wineserver" -k
  ) &
  watchdog=$!
  wait "$pid" && status=0 || status=$?
  wait "$watchdog" || true
  [[ ! -e "$timed_out" ]] || status=124
  rm -f "$timed_out"
  return "$status"
}

# The *_skip helpers print the reason a check cannot run, or nothing when it can.
# D3DMetal needs the imported toolkit and a variant that supports it; the launcher's own dry run says whether it
# would use it, so this script does not repeat its rules.
d3dmetal_skip() {
  local resolved
  resolved="$(GLUON_DRY_RUN=1 GLUON_D3D12=d3dmetal STEAM_COMPAT_DATA_PATH="$PFX" "$LAUNCHER" run /usr/bin/true 2>&1 |
    sed -n 's/^GLUON_RESOLVED=//p')"
  if [[ -z "$resolved" ]]; then
    echo "the launcher's dry run failed (run: GLUON_DRY_RUN=1 $LAUNCHER run /usr/bin/true)"
  elif [[ "$resolved" != *,d3dmetal ]]; then
    echo "the launcher would not use D3DMetal (GPTK not imported, or the $RUNTIME_VARIANT variant has no D3DMetal)"
  fi
}

# has <path under the runtime> <skip reason>
has() {
  if [[ -e "$RUNTIME/$1" ]]; then echo ""; else echo "$2"; fi
}

# Vulkan driver: KosmicKrisp ICD or MoltenVK (winevulkan loads lib/libMoltenVK.dylib directly).
vk_skip() {
  if [[ -e "$RUNTIME/lib/vulkan/kosmickrisp_icd.json" || -e "$RUNTIME/lib/libMoltenVK.dylib" ]]; then
    echo ""
  else
    echo "no Vulkan driver staged (KosmicKrisp/MoltenVK)"
  fi
}

# Rosetta translates x87 floating point far more slowly than SSE, so 32-bit Windows code built for x87 can fall
# behind real time (FAudio's mixer did, and games crackled). xaudio2_7.dll stands for all of Wine's 32-bit PE code:
# it is built with the same flags and is mostly float math, so an x87 build shows no scalar SSE at all.
check_pe_sse_math() {
  local dll="$RUNTIME/lib/wine/i386-windows/xaudio2_7.dll" sse
  [[ -f "$dll" ]] || { echo "$dll missing"; return 1; }
  sse="$(i686-w64-mingw32-objdump -d "$dll" | grep -c -E '[[:space:]](mulss|addss|subss|movss)[[:space:]]' || true)"
  [[ "$sse" -gt 0 ]] || { echo "no scalar SSE instructions in i386 xaudio2_7.dll (built for x87)"; return 1; }
}

# 32-bit ucrtbase must keep advapi32/user32 as delay-imports: when an import library is in the format lld cannot
# delay-load (GNU dlltool's long format), lld turns them into static imports, and they then initialise before the heap
# does, in a circle with ntdll and mpr. Read from objdump's private headers, which GNU and LLVM objdump print alike:
# the DLL names of the import table, and the size of the delay import directory in the data directory.
check_pe_delay_imports() {
  local dll="$RUNTIME/lib/wine/i386-windows/ucrtbase.dll" info imports delay_size
  [[ -f "$dll" ]] || { echo "$dll missing"; return 1; }
  info="$(i686-w64-mingw32-objdump -p "$dll")" || return 1
  imports="$(awk '/^The Import Tables/ { in_imp = 1; next } in_imp && /^The / { exit } in_imp && /DLL Name:/ { print $NF }' <<<"$info")"
  if grep -Eqi '^(advapi32|user32)\.dll$' <<<"$imports"; then
    echo "32-bit ucrtbase statically imports advapi32/user32: $(xargs <<<"$imports")"
    return 1
  fi
  delay_size="$(awk '$1 == "Entry" && /Delay Import Directory/ { print $4; exit }' <<<"$info")"
  [[ "$delay_size" =~ ^[0-9a-fA-F]+$ ]] || { echo "objdump printed no delay import directory entry"; return 1; }
  [[ $((16#$delay_size)) -gt 0 ]] || { echo "32-bit ucrtbase has an empty delay import directory"; return 1; }
}

# Only the arm64 variant builds its PE code with llvm-mingw and lld, whose delay-loading this check guards.
delay_imports_skip() {
  if [[ "$RUNTIME_VARIANT" == arm64 ]]; then
    echo ""
  else
    echo "cx builds PE code with mingw-w64, which has no delay imports to keep"
  fi
}

# Wine Gecko archives (32-bit and 64-bit) are staged in share/wine/gecko/ so mshtml works without an installer prompt.
check_wine_gecko() {
  local release
  for release in "$(gecko_release x86)" "$(gecko_release x86_64)"; do
    [[ -d "$RUNTIME/share/wine/gecko/$release" ]] || { echo "$release not staged"; return 1; }
  done
}

# D3DMetal is x86_64 only, so the arm64 variant never routes to it (ADR 0056) and has no D3DMetal routing to check.
d3dmetal_routing_skip() {
  if [[ "$RUNTIME_VARIANT" == arm64 ]]; then
    echo "the arm64 variant has no D3DMetal"
  else
    has lib/dxmt 'DXMT not staged'
  fi
}

# Hardware debug registers (Dr0-Dr7, EFLAGS.RF) require x86 breakpoint emulation (arm64+FEX runtime).
debug_registers_skip() {
  if [[ "$RUNTIME_VARIANT" == arm64 ]]; then
    echo ""
  else
    echo "Rosetta 2 does not emulate x86 hardware debug registers"
  fi
}

# The ID registers reach FEX through the registry, and a contended lock shows whether FEX uses the host's atomics
# (ADR 0061). The Rosetta 2 runtime has neither: it never reads the registers and runs locked instructions natively.
fex_host_features_skip() {
  if [[ "$RUNTIME_VARIANT" == arm64 ]]; then
    echo ""
  else
    echo "only the arm64 variant's FEX reads the host's features from the registry"
  fi
}

# The sample checks the registers for the features sysctl reports, so a host without LSE or LSE2 passes.
check_id_registers() {
  local lse lse2
  lse="$(sysctl -n hw.optional.arm.FEAT_LSE 2>/dev/null || echo 0)"
  lse2="$(sysctl -n hw.optional.arm.FEAT_LSE2 2>/dev/null || echo 0)"
  gluon_wined3d "$SAMPLES/id_registers_test.exe" "$lse" "$lse2"
}

# The floor of the condition variable sample, in wakes delivered per second to 16 waiters (32,000 expected): without the
# host's atomics it delivered 12, and with them 31,963 to 32,002 over many runs.
readonly CONDVAR_WAKE_FLOOR=16000

# The DXMT surface table is winemac's on the arm64 variant (ADR 0059).
dxmt_surface_skip() {
  if [[ "$RUNTIME_VARIANT" != arm64 ]]; then
    echo "only the arm64 variant's winemac creates the surfaces DXMT presents into"
  else
    has lib/dxmt 'DXMT not staged'
  fi
}

# The surface DXMT presents into follows its window and ends with its swapchain (ADR 0059). The sample changes the
# display mode twice and re-creates its swapchain, printing "marker:" lines, and win32u traces its client surfaces. Every
# surface created for DXMT (format 0, raw) must be marked as used; after each mode change its monitor_rect must be the
# monitor rectangle the sample printed before changing the mode, as its modes fill the display; one surface is alive
# per swapchain, and none is left once the swapchains are released.
check_dxmt_surface() {
  local log="$ROOT/build/smoke-dxmt-surface.log"
  mkdir -p "$ROOT/build"
  WINEDEBUG=+win gluon run "$PFX_DXMT" dxvk dxmt vkd3d "$SAMPLES/dxmt_surface_test.exe" >"$log" 2>&1 || {
    tail -n 3 "$log"
    return 1
  }
  tr -d '\r' <"$log" | awk '
    function fail(message) { print message; failed = 1 }
    function expect_live(count, when) {
      if (live != count) fail(live " DXMT surfaces alive " when ", expected " count)
    }
    / created [^ ,]+, format 0, raw 1,/ {
      key = $0; sub(/.* created /, "", key); sub(/,.*/, "", key)
      rect = $0; sub(/.*monitor_rect /, "", rect)
      surface_rect[key] = rect; alive[key] = 1; live++; unused[key] = 1; created++
    }
    /use_window_client_surface surface [^ ,]+, use 1/ {
      key = $0; sub(/.*surface /, "", key); sub(/,.*/, "", key); delete unused[key]
    }
    / updating [^ ,]+, toplevel / {
      key = $0; sub(/.* updating /, "", key); sub(/,.*/, "", key)
      if (key in alive) { rect = $0; sub(/.*monitor_rect /, "", rect); surface_rect[key] = rect }
    }
    / [^ ,]+ decreasing refcount to 0$/ {
      key = $0; sub(/ decreasing refcount to 0$/, "", key); sub(/.* /, "", key)
      if (key in alive) { delete alive[key]; live-- }
    }
    /^marker: display monitor rect / { expected = $0; sub(/.*monitor rect /, "", expected) }
    /^marker: mode [AB] applied/ {
      for (key in alive)
        if (surface_rect[key] != expected)
          fail("mode " $3 ": surface " key " has monitor_rect " surface_rect[key] ", the display " expected)
    }
    /^marker: swapchain 1 created/ { expect_live(1, "with one swapchain") }
    /^marker: swapchain 1 released/ { expect_live(0, "after its swapchain was released") }
    /^marker: swapchain 2 created/ { expect_live(1, "with the re-created swapchain") }
    /^marker: swapchain 2 released/ { expect_live(0, "after its swapchain was released") }
    /^marker: window destroyed/ { seen_end = 1 }
    END {
      if (!seen_end) fail("the sample did not reach its end")
      if (created != 2) fail(created + 0 " DXMT surfaces created for 2 swapchains")
      for (key in unused) fail("surface " key " was never marked as used")
      exit failed
    }'
}

# A process presents through DXMT into windows of another process (ADR 0067). The sample prints the place each of the two
# layers must take in the top-level window, below whose menu its client area starts; winemac traces the place it gives
# the layer in the presenting process, and the window's process traces that it hosts it.
check_dxmt_cross_process() {
  local log="$ROOT/build/smoke-dxmt-cross-process.log"
  mkdir -p "$ROOT/build"
  WINEDEBUG=+macdrv gluon run "$PFX_DXMT" dxvk dxmt vkd3d "$SAMPLES/dxmt_cross_process_test.exe" >"$log" 2>&1 || {
    grep '^dxmt_cross_process:' "$log" || tail -n 3 "$log"
    return 1
  }
  tr -d '\r' <"$log" | awk '
    function fail(message) { print message; failed = 1 }
    /^marker: layer expected at / { expected[++windows] = $NF }
    /:macdrv_client_surface_acquire_metal_swapchain layer of .* at / { placed[++layers] = $NF }
    /WM_MACDRV_CREATE_REMOTE_LAYER context_id/ { hosted++ }
    END {
      if (windows != 2 || layers != 2) fail(layers + 0 " layers placed for " windows + 0 " windows, expected 2")
      for (i = 1; i <= windows; i++)
        if (placed[i] != expected[i]) fail("layer " i " placed at " placed[i] ", expected " expected[i])
      if (hosted != 2) fail("the window\047s process hosted " hosted + 0 " layers, expected 2")
      exit failed
    }'
}

# check_steamclient <64|32> <valve|fallback>: the Steam client sample runs as a game through the launcher and the
# bridge, which write and read ActiveProcess like a real run. With "valve", the launcher's scratch app-support folder
# holds stand-ins for Valve's steamclient DLLs as setup would fetch them: ActiveProcess must name the copy the launcher
# placed in the prefix (the sample is told the file name), the sample finds it is the stand-in image, and lsteamclient still
# answers CreateInterface, reporting the unknown interface once. With "fallback" nothing was fetched: ActiveProcess
# must name lsteamclient.dll, and a copy left by an earlier case must be gone.
check_steamclient() {
  local bits="$1" files="$2" sample expected rc=0 log="$STEAMCLIENT_OUT/last-run.log"
  local status_file="$STEAMCLIENT_OUT/status" support="$STEAMCLIENT_OUT/support" count
  if [[ "$bits" == 64 ]]; then
    sample="$SAMPLES/steam_missing_iface_test.exe" expected=steamclient64.dll
  else
    sample="$SAMPLES/steam_missing_iface_test32.exe" expected=steamclient.dll
  fi
  rm -rf "$STEAMCLIENT_OUT"
  mkdir -p "$support/legacycompat"
  if [[ "$files" == valve ]]; then
    cp "$SAMPLES/standin64/steamclient64.dll" "$SAMPLES/standin32/steamclient.dll" "$support/legacycompat/"
  else
    expected=lsteamclient.dll
  fi
  (
    export SteamAppId=12345 GLUON_APP_SUPPORT="$support" GLUON_LOG_FILE="$log" GLUON_STEAM_STATUS_FILE="$status_file"
    gluon waitforexitandrun "$PFX_STEAMCLIENT" wined3d wined3d wined3d "$sample" "$expected"
  ) || { tail -n 5 "$log"; return 1; }
  count="$(grep -c '^gluon: steam: missing interface SteamGluonMissingTest999 (appid 12345)$' "$log" || true)"
  if [[ "$rc" == 0 && "$count" != 1 ]]; then
    echo "expected 1 stderr missing-interface line, got $count"
    rc=1
  fi
  if [[ "$rc" == 0 && "$(wc -l <"$status_file" 2>/dev/null | tr -d ' ')" != 1 ]]; then
    echo "expected 1 JSONL line in status file: $(cat "$status_file" 2>/dev/null || true)"
    rc=1
  fi
  if [[ "$rc" == 0 ]] && ! jq -e '.source == "lsteamclient" and .event == "missing_interface" and .interface == "SteamGluonMissingTest999" and .appid == "12345" and (.time | length > 0)' "$status_file" >/dev/null 2>&1; then
    echo "unexpected JSONL payload: $(cat "$status_file" 2>/dev/null || true)"
    rc=1
  fi
  return "$rc"
}

# A launcher that starts the game and exits, run the way Steam runs a game: the pid ActiveProcess names, which
# steam_api checks, must still be a running process when the game checks it after the launcher has exited, because the
# bridge stays until every game process has exited (ADR 0054). The game reports in a file, as the run's exit code is
# the launcher's (the bridge returns the code of the process it started): the sample's launcher exits with 42.
check_launcher_chain() {
  local out="$ROOT/build/smoke-launcher-chain" result reported code=0
  result="$out/result"
  rm -rf "$out"
  mkdir -p "$out"
  gluon waitforexitandrun "$PFX" wined3d wined3d wined3d "$SAMPLES/steam_launcher_chain_test.exe" \
    "$(windows_path "$result")" || code=$?
  [[ "$code" == 42 ]] || { echo "the run's exit code is $code, expected the launcher's 42"; return 1; }
  [[ -f "$result" ]] || { echo "the run ended before the game reported"; return 1; }
  reported="$(tr -d '\r' <"$result")"
  [[ "$reported" == alive ]] || { echo "the game found ActiveProcess's pid $reported, expected alive"; return 1; }
}

# `gluon runprogram` (Gluon.app's verb, ADR 0069) starts the program with Wine's shell, as a host path, with no Steam
# bridge, and keeps a log per game. It opens in the Windows the game left, here the shared prefix the items above made.
# The dry run says all this without starting Wine.
check_run_program() {
  local report
  report="$(GLUON_DRY_RUN=1 SteamAppId=1 STEAM_COMPAT_DATA_PATH="$PFX" "$LAUNCHER" runprogram /usr/bin/true 2>&1)" ||
    { echo "the launcher's dry run failed"; return 1; }
  grep -qx 'start.exe' <<<"$report" || { echo "the command does not run Wine's start.exe"; return 1; }
  grep -qx '/unix' <<<"$report" || { echo "the program is not given as a host path (/unix)"; return 1; }
  ! grep -q 'gluon_bridge' <<<"$report" || { echo "a program must not run behind the Steam bridge"; return 1; }
  grep -q 'last-program-1\.log$' <<<"$report" || { echo "the program does not have the game's program log"; return 1; }
}

# D3D10/11 routed to D3DMetal must still give a 32-bit process DXMT's i386 DLLs, because the GPTK has no i386 directory
# and DXMT follows it on the DLL path (ADR 0042). A stand-in GPTK folder (the x86_64-windows directory, no D3DMetal
# files) makes the launcher route to D3DMetal without the imported toolkit. winemetal.dll exists only in DXMT, so the
# sample loading it, and drawing, shows that the 32-bit process was routed to DXMT. The sample runs in the DXMT prefix.
check_d3dmetal_routing_32bit() {
  local gptk="$ROOT/build/smoke-gptk-standin" log="$ROOT/build/smoke-gptk-routing.log" resolved
  rm -rf "$gptk"
  mkdir -p "$gptk/wine/x86_64-windows"
  resolved="$(GLUON_GPTK_DIR="$gptk" GLUON_DRY_RUN=1 GLUON_D3D11=d3dmetal STEAM_COMPAT_DATA_PATH="$PFX_DXMT" \
    "$LAUNCHER" run /usr/bin/true 2>&1 | sed -n 's/^GLUON_RESOLVED=//p')"
  [[ "$resolved" == *,d3dmetal,* ]] || { echo "the launcher would not route D3D11 to D3DMetal ($resolved)"; rm -rf "$gptk"; return 1; }
  GLUON_GPTK_DIR="$gptk" WINEDEBUG=+loaddll gluon run "$PFX_DXMT" dxvk d3dmetal vkd3d "$SAMPLES/d3d10_test32.exe" >"$log" 2>&1 ||
    { tail -n 3 "$log"; rm -rf "$gptk"; return 1; }
  rm -rf "$gptk"
  grep -q 'Loaded L"[^"]*winemetal.dll"' "$log" || { echo "the 32-bit process did not load DXMT's winemetal.dll"; return 1; }
}

# A prefix that Wine creates holds the defaults of Gluon's wine.inf: EmulateModeset (ADR 0045) and no crash dialog
# (ADR 0049). A fresh prefix is used so that a registry left by an older run cannot hide a missing default.
check_wine_inf_defaults() {
  local fresh="$ROOT/build/smoke-prefix-fresh" modeset dialog
  rm -rf "$fresh"
  mkdir -p "$fresh"
  modeset="$(gluon run "$fresh" wined3d wined3d wined3d reg query 'HKCU\Software\Wine\X11 Driver' /v EmulateModeset)" ||
    { echo "$modeset"; return 1; }
  dialog="$(gluon run "$fresh" wined3d wined3d wined3d reg query 'HKCU\Software\Wine\WineDbg' /v ShowCrashDialog)" ||
    { echo "$dialog"; return 1; }
  [[ "$modeset" =~ EmulateModeset[[:space:]]+REG_SZ[[:space:]]+Y ]] || { echo "EmulateModeset is not Y: $modeset"; return 1; }
  [[ "$dialog" =~ ShowCrashDialog[[:space:]]+REG_DWORD[[:space:]]+0x0 ]] || { echo "ShowCrashDialog is not 0: $dialog"; return 1; }
}

# A fullscreen GUI program that crashes, run the way Steam runs a game (output in a log file): the run ends instead of
# waiting for a crash dialog, with the crash status, and winedbg's backtrace is in the log (ADR 0049). A hang is cut
# after 90 s.
check_crash_backtrace() {
  local log="$ROOT/build/smoke-crash.log" status=0
  rm -f "$log"
  GLUON_LOG_FILE="$log" with_timeout 90 "$PFX" \
    gluon waitforexitandrun "$PFX" wined3d wined3d wined3d "$SAMPLES/fullscreen_crash_test.exe" 200 || status=$?
  [[ "$status" != 0 ]] || { echo "the crashing sample exited with status 0"; return 1; }
  [[ "$status" != 124 ]] || { echo "the crashing sample was still running after 90 s (a crash dialog?)"; return 1; }
  grep -q 'fullscreen_crash: crashing' "$log" || { echo "the sample did not reach its crash: $(tail -n 1 "$log")"; return 1; }
  grep -q '^Backtrace:' "$log" || { echo "no winedbg backtrace in the log: $(tail -n 1 "$log")"; return 1; }
}

# The debugger Wine starts for a crashed program gets the program's environment with WINEDEBUG emptied, and nothing
# else changed (patches/wine-*/debugger-environment.patch). A prefix of its own makes the sample its AeDebug debugger;
# the sample writes its environment before it crashes, and again as the debugger.
check_debugger_environment() {
  local prefix="$PFX-debugger-env" out="$ROOT/build/smoke-debugger-env" sample debugger
  local aedebug='HKLM\Software\Microsoft\Windows NT\CurrentVersion\AeDebug'
  mkdir -p "$prefix"
  sample="$(windows_path "$SAMPLES/debugger_env_test.exe")"
  debugger="\"$sample\" \"$(windows_path "$out/debugger.txt")\" %ld %ld"
  gluon run "$prefix" wined3d wined3d wined3d reg add "$aedebug" /v Debugger /t REG_SZ /d "$debugger" /f >/dev/null ||
    { echo "could not set the AeDebug debugger"; return 1; }
  # The launcher orders the environment differently on each run, and in some orders a damaged variable is one Wine
  # sets again in the new process (WINELOADER), which hides the damage; three crashes make missing it unlikely.
  crash_with_debugger "$prefix" "$out" && crash_with_debugger "$prefix" "$out" && crash_with_debugger "$prefix" "$out"
}

# crash_with_debugger <prefix> <out dir>: one crash of check_debugger_environment, compared in <out dir>.
crash_with_debugger() {
  local prefix="$1" out="$2" changed
  rm -rf "$out"
  mkdir -p "$out"
  if gluon run "$prefix" wined3d wined3d wined3d "$SAMPLES/debugger_env_test.exe" crash \
    "$(windows_path "$out/program.txt")"; then
    echo "the crashing sample exited with status 0"
    return 1
  fi
  [[ -f "$out/program.txt" && -f "$out/debugger.txt" ]] || { echo "the sample or the debugger did not run"; return 1; }
  grep -q '^WINEDEBUG=.' "$out/program.txt" || { echo "the program ran without WINEDEBUG"; return 1; }
  changed="$(diff <(sed 's/^WINEDEBUG=.*/WINEDEBUG=/' "$out/program.txt" | sort) <(sort "$out/debugger.txt"))" ||
    { echo "the debugger's environment differs: $(head -n 4 <<<"$changed" | tr '\n' ' ')"; return 1; }
}

# Steam passes its overlay libraries to `gluon waitforexitandrun`, and the game must get them in its own process
# whether or not it uses Steamworks, and nothing else may (wineserver, services, the bridge). Stand-ins for Valve's
# overlay and Gluon's shim write a line naming the process each time they load or install; the launcher, the bridge
# and Wine's promotion of the game's DYLD_INSERT_LIBRARIES are the real ones. The samples are the game, so their
# directory is the install directory Steam would pass.
# check_overlay_loading <sample exe> [VAR=value...]
check_overlay_loading() {
  local sample="$1" out="$ROOT/build/smoke-overlay" arch=x86_64 rc=0 pids loads event assignment
  local marker="$out/marker"
  shift
  [[ "$RUNTIME_VARIANT" != arm64 ]] || arch=arm64
  rm -rf "$out"
  mkdir -p "$out/support"
  make -s -C "$ROOT/components/overlay-loader" standins ARCH="$arch" BUILD_DIR="$out/bin" || return 1
  (
    for assignment in "$@"; do declare -x "$assignment"; done
    export STEAM_COMPAT_INSTALL_PATH="$SAMPLES" GLUON_STANDIN_MARKER="$marker" GLUON_APP_SUPPORT="$out/support" \
      GLUON_LOG_FILE="$out/last-run.log" STEAM_DYLD_INSERT_LIBRARIES="$out/bin/standin_overlay.dylib" \
      GLUON_OVERLAY_SHIM="$out/bin/standin_shim.dylib" GLUON_OVERLAY_GLFIX=0
    gluon waitforexitandrun "$PFX" wined3d wined3d wined3d "$sample"
  ) || rc=1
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
  mono="$RUNTIME/share/wine/mono/$(mono_release "$RUNTIME_VARIANT")"
  [[ -f "$mono/lib/mono/4.5/mcs.exe" ]] || { echo "Wine Mono is not staged in $mono"; return 1; }
  rm -rf "$out"
  mkdir -p "$out"
  gluon_wined3d "$mono/lib/mono/4.5/mcs.exe" "-out:Z:$out/managed_test.exe" \
    "Z:$ROOT/tests/samples/managed_test.cs" || return 1
  printed="$(gluon_wined3d "$out/managed_test.exe")" || return 1
  [[ "${printed//$'\r'/}" == *"gluon-managed-ok 4"* ]] || { echo "the managed sample printed: $printed"; return 1; }
}

# A message that does not fit ntdll's 1024-byte debug buffer must be cut, not abort the process: the sample writes a
# 4000-byte line and the cut shows as the truncation marker.
check_long_debug_message() {
  local printed
  printed="$(gluon_wined3d "$SAMPLES/debug_overflow_test.exe" 2>&1)" || true
  [[ "$printed" == *"debug_overflow: OK"* ]] || { echo "${printed##*$'\n'}"; return 1; }
  [[ "$printed" == *"...[truncated]"* ]] || { echo "the long message was not cut"; return 1; }
}

# A game in a Steam library with a long path and a name outside ASCII, run as Steam runs it (its install path in the
# environment): the game drive makes the library S:, so the process starts from S:\steamapps\common\... (ADR 0053) and
# not from Z:\ and the whole Mac path; a run without Steam's variables keeps the drive; GLUON_GAME_DRIVE=0 leaves the
# game on Z:.
check_game_drive() {
  local library="$GAMEDRIVE_OUT/Library/Application Support/Steam" name='My Game – Édition' game printed
  game="$library/steamapps/common/$name"
  mkdir -p "$game" || return 1
  cp "$SAMPLES/module_path_test.exe" "$game/" || return 1
  printed="$(STEAM_COMPAT_INSTALL_PATH="$game" \
    gluon run "$PFX_GAMEDRIVE" wined3d wined3d wined3d "$game/module_path_test.exe" 2>&1)" || { echo "$printed"; return 1; }
  [[ "$printed" == *"module_path: S:\\steamapps\\common\\$name\\module_path_test.exe"* ]] ||
    { echo "not started from S:: ${printed##*$'\n'}"; return 1; }
  printed="$(gluon run "$PFX_GAMEDRIVE" wined3d wined3d wined3d "$game/module_path_test.exe" 2>&1)" ||
    { echo "$printed"; return 1; }
  [[ "$printed" == *"module_path: S:\\"* ]] || { echo "a run without Steam's variables lost S:: ${printed##*$'\n'}"; return 1; }
  printed="$(GLUON_GAME_DRIVE=0 STEAM_COMPAT_INSTALL_PATH="$game" \
    gluon run "$PFX_GAMEDRIVE" wined3d wined3d wined3d "$game/module_path_test.exe" 2>&1)" || { echo "$printed"; return 1; }
  [[ "$printed" == *"module_path: Z:"* ]] || { echo "GLUON_GAME_DRIVE=0 did not leave the game on Z:: ${printed##*$'\n'}"; return 1; }
}

# One run at a time per checkout: the checks share the prefix, build/smoke-* and the Wine server, and two runs
# corrupt each other's results (a marker file with the lines of both, a compile that finds its output replaced).
lock_smoke_run() {
  local lock="$ROOT/build/smoke.lock" holder
  mkdir -p "$ROOT/build"
  if ! mkdir "$lock" 2>/dev/null; then
    holder="$(cat "$lock/pid" 2>/dev/null || true)"
    if [[ -n "$holder" ]] && kill -0 "$holder" 2>/dev/null; then
      echo "another smoke.sh run (pid $holder) is using this checkout's prefix; wait for it"
      exit 1
    fi
    rm -rf "$lock"
    mkdir "$lock"
  fi
  echo $$ >"$lock/pid"
  # Also on an interruption: the exit status is the shell's usual one for the signal, and the trap on EXIT runs.
  trap cleanup_smoke_run EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

# What a run leaves only while it runs: the lock and the stand-ins of the Steam client checks, which live in a prefix and
# a folder of their own.
cleanup_smoke_run() {
  rm -rf "$ROOT/build/smoke.lock" "$PFX_STEAMCLIENT" "$STEAMCLIENT_OUT" "$PFX_GAMEDRIVE" "$GAMEDRIVE_OUT"
}

main() {
  lock_smoke_run
  rm -rf "$PFX_STEAMCLIENT" "$STEAMCLIENT_OUT" "$PFX_GAMEDRIVE" "$GAMEDRIVE_OUT" # left by a run that was killed
  if [[ ! -x "$RUNTIME/bin/wine" || -z "$RUNTIME_VARIANT" ]]; then
    echo "$RUNTIME is not a built runtime; run ./scripts/build.sh --variant=${VARIANT}"
    exit 1
  fi
  if [[ ! -x "$LAUNCHER" ]]; then
    echo "$LAUNCHER is not built; run ./scripts/build-tool.sh"
    exit 1
  fi
  mkdir -p "$PFX" "$PFX_DXMT"
  export WINEDEBUG=-all

  run_check "wine cmd /c ver" 1 "" \
    gluon_wined3d cmd /c ver
  run_check "Win32 dialogs have a size (FreeType and fonts)" 1 "" \
    gluon_wined3d "$SAMPLES/text_metrics_test.exe"
  run_check "a window that repaints without end still gets its timers" 1 "" \
    gluon_wined3d "$SAMPLES/paint_timer_test.exe"
  run_check "a short non-blocking send finishes in the background without failing select()" 1 "" \
    gluon_wined3d "$SAMPLES/socket_short_write_test.exe"
  run_check "GStreamer decodes MPEG-1 video and MP2 audio (Media Foundation)" 1 "" \
    gluon_wined3d "$SAMPLES/media_test.exe" mf "Z:$SAMPLE_MEDIA/clip.mpg" 20
  run_check "GStreamer decodes WMV and WMA (Windows Media sync reader)" 1 "" \
    gluon_wined3d "$SAMPLES/media_test.exe" wm "Z:$SAMPLE_MEDIA/clip.wmv" 20
  run_check "a long debug message does not abort Wine" 1 "" check_long_debug_message
  # A loop inside a constant branch can hang the compiler, so these two run under a timeout.
  run_check "the shader compiler builds games' shaders and reflection is complete (32-bit)" 1 "" \
    with_timeout 120 "$PFX" gluon_wined3d "$SAMPLES/d3dcompiler_test32.exe"
  run_check "the shader compiler builds games' shaders and reflection is complete" 1 "" \
    with_timeout 120 "$PFX" gluon_wined3d "$SAMPLES/d3dcompiler_test.exe"
  run_check "D3D10 via DXMT" 1 "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX_DXMT" dxvk dxmt vkd3d "$SAMPLES/d3d10_test.exe"
  run_check "DXMT's surface follows its window and ends with its swapchain" 1 "$(dxmt_surface_skip)" \
    check_dxmt_surface
  run_check "DXMT presents into a window of another process, at its place" 1 "$(dxmt_surface_skip)" \
    check_dxmt_cross_process
  run_check "D3D10 via DXMT (32-bit)" 1 "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX_DXMT" dxvk dxmt vkd3d "$SAMPLES/d3d10_test32.exe"
  run_check "a 32-bit process under D3DMetal routing resolves DXMT's i386 DLLs" 1 "$(d3dmetal_routing_skip)" \
    check_d3dmetal_routing_32bit
  run_check "D3D11 via DXMT" 1 "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX" dxvk dxmt vkd3d "$SAMPLES/d3d11_test.exe"
  run_check "DXMT placed memory in a 32-bit process" 1 "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX" dxvk dxmt vkd3d "$SAMPLES/d3d11_placed_memory_test32.exe"
  run_check "DXMT placed memory after a module without NX_COMPAT loads late" 1 "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX" dxvk dxmt vkd3d "$SAMPLES/d3d11_placed_memory_late_test32.exe"
  run_check "DXMT argument buffer ring in a 32-bit process" 1 "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX" dxvk dxmt vkd3d "$SAMPLES/d3d11_argument_buffer_test32.exe"
  run_check "DXMT small placed buffers share host pages in a 32-bit process" 1 "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX" dxvk dxmt vkd3d "$SAMPLES/d3d11_small_placed_memory_test32.exe"
  run_check "DXMT placed memory of random sizes keeps its contents and goes back in a 32-bit process" 1 \
    "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX" dxvk dxmt vkd3d "$SAMPLES/d3d11_placed_memory_stress_test32.exe"
  run_check "DXMT places small buffers in a fragmented address space of a 32-bit process" 1 \
    "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX" dxvk dxmt vkd3d "$SAMPLES/d3d11_placed_memory_fragmented_test32.exe"
  run_check "DXMT drops draw calls without a vertex shader" 1 "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX" dxvk dxmt vkd3d "$SAMPLES/d3d11_no_vertex_shader_test.exe"
  run_check "DXMT drops draw calls without a vertex shader (32-bit)" 1 "$(has lib/dxmt 'DXMT not staged')" \
    gluon run "$PFX" dxvk dxmt vkd3d "$SAMPLES/d3d11_no_vertex_shader_test32.exe"
  run_check "D3D9 via DXVK+Vulkan" 0 "$(vk_skip)" \
    gluon run "$PFX" dxvk dxvk vkd3d "$SAMPLES/d3d9_test.exe"
  run_check "D3D11 via DXVK+Vulkan" 0 "$(vk_skip)" \
    gluon run "$PFX" dxvk dxvk vkd3d "$SAMPLES/d3d11_test.exe"
  run_check "D3D12 via vkd3d-proton" 0 "$(vk_skip)" \
    gluon run "$PFX" dxvk dxmt vkd3d "$SAMPLES/d3d12_test.exe"
  run_check "D3D12 via D3DMetal" 0 "$(d3dmetal_skip)" \
    gluon run "$PFX" dxvk d3dmetal d3dmetal "$SAMPLES/d3d12_test.exe"
  run_check "32-bit Windows code uses SSE math" 1 "" check_pe_sse_math
  run_check "32-bit ucrtbase keeps advapi32/user32 delay-loaded" 1 "$(delay_imports_skip)" check_pe_delay_imports
  run_check "x86-64 hardware debug registers (Dr0-Dr7, EFLAGS.RF)" 1 "$(debug_registers_skip)" \
    gluon_wined3d "$SAMPLES/debug_registers_test.exe"
  run_check "the CPU ID registers are in the registry (LSE, LSE2)" 1 "$(fex_host_features_skip)" check_id_registers
  run_check "a condition variable wakes its waiters at the host's rate (32-bit)" 1 \
    "$(fex_host_features_skip)" gluon_wined3d "$SAMPLES/condvar_wake_test32.exe" "$CONDVAR_WAKE_FLOOR"
  run_check "x87 instructions keep callee-saved registers" 1 "" \
    gluon_wined3d "$SAMPLES/x87_callee_saved_test.exe"
  run_check "x87 instructions keep callee-saved registers (32-bit)" 1 "" \
    gluon_wined3d "$SAMPLES/x87_callee_saved_test32.exe"
  run_check "wine.inf defaults reach a new prefix" 1 "" check_wine_inf_defaults
  run_check "runprogram opens a program with Wine's shell and its own log" 1 "" check_run_program
  run_check "a crash ends the run with winedbg's backtrace in the log" 1 "" check_crash_backtrace
  run_check "the crash debugger gets the program's environment, WINEDEBUG emptied" 1 "" check_debugger_environment
  run_check "a game in a long library path starts from the game drive S:" 1 "" check_game_drive
  run_check "Wine Gecko is staged (32-bit and 64-bit)" 1 "" check_wine_gecko
  run_check "Wine Mono runs a .NET exe" 1 "" check_managed_exe
  run_check "Wine Gecko hosts an HTML document (64-bit)" 1 "" \
    gluon_wined3d "$SAMPLES/mshtml_test.exe"
  run_check "Wine Gecko hosts an HTML document (32-bit)" 1 "" \
    gluon_wined3d "$SAMPLES/mshtml_test32.exe"
  run_check "Valve's steamclient64.dll is the module and runs lsteamclient (64-bit)" 1 "" check_steamclient 64 valve
  run_check "Valve's steamclient.dll is the module and runs lsteamclient (32-bit)" 1 "" check_steamclient 32 valve
  run_check "without Valve's files ActiveProcess names lsteamclient (64-bit)" 1 "" check_steamclient 64 fallback
  run_check "without Valve's files ActiveProcess names lsteamclient (32-bit)" 1 "" check_steamclient 32 fallback
  run_check "ActiveProcess's pid lives until the game started by a launcher exits" 1 "" check_launcher_chain
  run_check "Steam overlay loads in a game without Steamworks" 1 "" \
    check_overlay_loading "$SAMPLES/text_metrics_test.exe"
  run_check "Steam overlay loads once in a game with Steamworks" 1 "" \
    check_overlay_loading "$SAMPLES/steam_missing_iface_test.exe" SteamAppId=12345 \
    GLUON_STEAM_STATUS_FILE="$ROOT/build/smoke-overlay-status"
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
