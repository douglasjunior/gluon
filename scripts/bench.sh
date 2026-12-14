#!/bin/bash
# Gluon benchmark harness: launches a game through the Steam-style `gluon waitforexitandrun`
# path, waits for warm-up, then measures FPS (Apple Metal HUD logging), CPU% and RSS.
#
# Usage: scripts/bench.sh <captain-spirit|little-nightmares|guacamelee|witcher3|appid:relative/exe> [tag]
# Env:   WARMUP=60 DURATION=40 (seconds), any GLUON_* / DXMT_* / WINE* variable is passed through.
#        GLUON_RUNTIME_ROOT selects the runtime (default dist/runtimes/cx); the launcher is dist/tool/gluon.
#        BENCH_SERIES=1 (wined3d +fps only) also writes mean fps per 10 s to build/bench/<stamp>.series.
#        BENCH_STEAM_OVERLAY=1 injects Valve's overlay like Steam does (STEAM_DYLD_INSERT_LIBRARIES = steamloader +
#        gameoverlayrenderer from Steam.AppBundle), so overlay A/B runs are reproducible without Steam.
# Output: one summary line on stdout, appended to build/bench/results.tsv; raw data in build/bench/.
#
# FPS source: MTL_HUD_ENABLED=1 + MTL_HUD_LOG_ENABLED=1 make libMTLHud emit os_log lines
# "metal-HUD: <frame>,<...>" about once per second (subsystem com.apple.metal.hud, category Logging).
# <frame> is a cumulative presented-frame counter; FPS = delta frames / delta time.
#
# No `set -e` on purpose: the measurement tolerates failing probes (ps, kill, grep) and always runs cleanup.
set -uo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly STEAM_DIR="${STEAM_ROOT:-$HOME/Library/Application Support/Steam}"
readonly GAME="${1:?usage: bench.sh <game> [tag]}"
readonly TAG="${2:-run}"
readonly WARMUP="${WARMUP:-60}"
readonly DURATION="${DURATION:-40}"
readonly OUT="$ROOT/build/bench"
GLUON_RUNTIME_ROOT="$(absolute_path "${GLUON_RUNTIME_ROOT:-$DIST}" "$PWD")"
export GLUON_RUNTIME_ROOT
readonly RUNTIME="$GLUON_RUNTIME_ROOT"
readonly COMPAT_ROOT="${BENCH_COMPAT_ROOT:-$STEAM_DIR/steamapps/compatdata}"

# Resolved per run.
APPID="" EXE="" BASE="" PFX="" STAMP=""
# Process ids and measurement state.
CAFFEINATE_PID="" HUD_LOG_PID="" LAUNCHER_PID="" GAME_PID=""
T0="" T1="" C0="" C1="" MARK="" BUSY="" SERIES_LAST="" SERIES_COUNT=0
avg="" mn="" n=""

# Sets APPID and EXE (path relative to the Steam root) for the requested game.
resolve_game() {
  case "$GAME" in
    captain-spirit)
      APPID=845070
      EXE="steamapps/common/CaptainSpirit/CaptainSpirit/Binaries/Win64/CaptainSpirit-Win64-Shipping.exe"
      ;;
    little-nightmares)
      APPID=424840
      EXE="steamapps/common/Little Nightmares/Atlas/Binaries/Win64/LittleNightmares.exe"
      ;;
    guacamelee)
      APPID=275390
      : "${WINEDEBUG:=-all,+fps}" # D3D9/GL: no Metal HUD, use wined3d's fps channel
      EXE="steamapps/common/DrinkBox_Game4/Game.exe"
      ;;
    witcher3)
      APPID=292030
      EXE="steamapps/common/The Witcher 3/bin/x64/witcher3.exe"
      [[ -e "$STEAM_DIR/$EXE" ]] || EXE="steamapps/common/The Witcher 3/bin/x64_dx12/witcher3.exe"
      ;;
    *:*)
      APPID="${GAME%%:*}"
      EXE="${GAME#*:}"
      ;;
    *)
      echo "unknown game $GAME" >&2
      exit 2
      ;;
  esac
  if [[ -n "${WINEDEBUG:-}" ]]; then export WINEDEBUG; fi
}

# cputime <pid>: accumulated CPU time in seconds.
cputime() { ps -o cputime= -p "$1" 2>/dev/null | awk -F'[:]' '{s=0; for(i=1;i<=NF;i++) s=s*60+$i; print s}'; }

prepare_run() {
  mkdir -p "$OUT"
  BASE="$(basename "$EXE")"
  PFX="$COMPAT_ROOT/$APPID/pfx"
  STAMP="$(date +%H%M%S)-$GAME-$TAG"
  if pgrep -f "$BASE" >/dev/null; then
    echo "bench: $BASE already running, aborting" >&2
    exit 3
  fi
  BUSY=$(pgrep -f "make|clang" | wc -l | tr -d ' ')
  cd "$STEAM_DIR/$(dirname "$EXE")" || exit 1
}

cleanup() {
  if [[ -n "${GAME_PID:-}" ]]; then kill "$GAME_PID" 2>/dev/null; fi
  kill "$LAUNCHER_PID" "$HUD_LOG_PID" "$CAFFEINATE_PID" 2>/dev/null
  WINEPREFIX="$PFX" "$RUNTIME/bin/wineserver" -k 2>/dev/null
  sleep 2
}

# Starts the display keep-awake, the Metal HUD log capture and the game launcher in the background.
start_processes() {
  local overlay=()
  local steam_macos
  # Presents stall (no HUD frames) while the display sleeps: wake it and keep it awake for the run.
  caffeinate -d -u -t $((WARMUP + DURATION + 150)) &
  CAFFEINATE_PID=$!
  /usr/bin/log stream --style compact --predicate 'eventMessage CONTAINS "metal-HUD:" AND subsystem == "com.apple.metal.hud"' >"$OUT/$STAMP.hud" 2>&1 &
  HUD_LOG_PID=$!
  if [[ "${BENCH_STEAM_OVERLAY:-0}" == 1 ]]; then
    steam_macos="$STEAM_DIR/Steam.AppBundle/Steam/Contents/MacOS"
    overlay=("STEAM_DYLD_INSERT_LIBRARIES=$steam_macos/steamloader.dylib:$steam_macos/gameoverlayrenderer.dylib${BENCH_EXTRA_INSERT:+:$BENCH_EXTRA_INSERT}" "STEAM_COMPAT_APP_ID=$APPID")
  fi
  env ${overlay[@]+"${overlay[@]}"} STEAM_COMPAT_DATA_PATH="$COMPAT_ROOT/$APPID" STEAM_COMPAT_CLIENT_INSTALL_PATH="$STEAM_DIR" \
    SteamAppId="$APPID" SteamGameId="$APPID" MTL_HUD_ENABLED=1 MTL_HUD_LOG_ENABLED=1 \
    GLUON_LOG_FILE="$OUT/$STAMP.out" "$TOOL_DIST/gluon" waitforexitandrun "./$BASE" >"$OUT/$STAMP.out" 2>&1 &
  LAUNCHER_PID=$!
}

# Waits for the game process (up to 120 s), then for the warm-up.
wait_for_game() {
  local _
  for _ in $(seq 120); do
    GAME_PID=$(pgrep -f "^\./$BASE" | head -1)
    [[ -z "$GAME_PID" ]] || break
    sleep 1
  done
  [[ -n "${GAME_PID:-}" ]] || { echo "bench: game process never started" >&2; exit 4; }
  sleep "$WARMUP"
  kill -0 "$GAME_PID" 2>/dev/null || { echo "bench: game exited during warm-up" >&2; exit 5; }
}

# BENCH_SERIES=1: mean fps of the wined3d "approx NN fps" lines since the previous sample.
print_series_sample() {
  local series_last="$1"
  grep -ao "approx [0-9.]*fps" "$OUT/$STAMP.out" | awk -v n="${SERIES_COUNT:-0}" -v t="$((series_last - T0))" \
    'NR>n{s+=$2;c++} END{printf "t=%d fps=%.1f n=%d\n",t,(c?s/c:0),c}' | tee -a "$OUT/$STAMP.series"
  SERIES_COUNT=$(grep -ao "approx [0-9.]*fps" "$OUT/$STAMP.out" | wc -l | tr -d ' ')
}

# Samples the game's RSS every 2 s for DURATION seconds, and the CPU time at both ends.
measure() {
  T0=$(date +%s)
  C0=$(cputime "$GAME_PID")
  : >"$OUT/$STAMP.rss"
  MARK=$(date '+%Y-%m-%d %H:%M:%S')
  while [[ $(($(date +%s) - T0)) -lt "$DURATION" ]]; do
    ps -o rss= -p "$GAME_PID" >>"$OUT/$STAMP.rss"
    sleep 2
    # Per-10 s fps (wined3d +fps).
    if [[ "${BENCH_SERIES:-0}" == 1 && $(($(date +%s) - ${SERIES_LAST:-$T0})) -ge 10 ]]; then
      SERIES_LAST=$(date +%s)
      print_series_sample "$SERIES_LAST"
    fi
  done
  T1=$(date +%s)
  C1=$(cputime "$GAME_PID")
  sleep 2
}

# Metal HUD lines: "<date> <time>.<frac> ... metal-HUD: <frame>,". The timestamps are only subtracted, so they are
# converted with plain civil-date arithmetic. One log line is emitted per process/log path: keep the first one per
# frame counter value. Writes "<epoch seconds> <frame counter>" lines to the file given as $1.
extract_hud_points() {
  awk -v mark="$MARK" '
    function days(y, m, d,   a, yy, mm) {  # days since a fixed epoch (proleptic Gregorian)
      a = int((14 - m) / 12); yy = y + 4800 - a; mm = m + 12 * a - 3
      return d + int((153 * mm + 2) / 5) + 365 * yy + int(yy / 4) - int(yy / 100) + int(yy / 400)
    }
    match($0, /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]\.[0-9]+/) && $0 ~ /metal-HUD: [0-9]+,/ {
      ts = substr($0, 1, RLENGTH)
      if (substr(ts, 1, 19) < mark) next
      split(substr(ts, 1, 10), d, "-"); split(substr(ts, 12, 8), h, ":")
      t = days(d[1] + 0, d[2] + 0, d[3] + 0) * 86400 + h[1] * 3600 + h[2] * 60 + h[3] + ("0" substr(ts, 20)) + 0
      s = $0; sub(/.*metal-HUD: /, "", s); f = s + 0
      if (!(f in seen)) { seen[f] = 1; printf "%.6f %d\n", t, f }
    }' "$OUT/$STAMP.hud" 2>/dev/null | sort -n -k1,1 -k2,2n >"$1"
}

# Sets avg (mean fps), mn (lowest per-interval fps) and n (samples) from the HUD points file $1; the file $1.flag is
# non-empty when no fps could be computed.
summarize_hud_points() {
  read -r avg mn n < <(awk '
    { t[NR] = $1; f[NR] = $2 }
    END {
      mn = 0; k = 0
      for (i = 2; i <= NR; i++) if (t[i] > t[i-1] && f[i] >= f[i-1]) { v = (f[i] - f[i-1]) / (t[i] - t[i-1]); if (!k++ || v < mn) mn = v }
      avg = (NR > 1 && t[NR] > t[1]) ? (f[NR] - f[1]) / (t[NR] - t[1]) : 0
      printf "%s %s %d\n", avg, (k ? mn : 0), NR
      if (k == 0) print "NOFPS" > "/dev/stderr"
    }' "$1" 2>"$1.flag")
}

# wined3d fps channel fallback: "approx 61.20fps" every 1.5 s, take the last DURATION worth. (Game stdout can
# interleave on the same line, so search anywhere.)
wined3d_fps_fallback() {
  local keep a2 m2 n2
  keep=$(((T1 - T0) * 2 / 3))
  [[ "$keep" -ge 1 ]] || keep=1
  read -r a2 m2 n2 < <(grep -aoE 'approx [0-9]+(\.[0-9]+)?fps' "$OUT/$STAMP.out" | sed -E 's/approx ([0-9.]+)fps/\1/' | tail -n "$keep" \
    | awk '{ s += $1; if (NR == 1 || $1 < m) m = $1 } END { if (NR) printf "%s %s %d\n", s / NR, m, NR; else print "0 0 " n0 }' n0="$n")
  # Single brackets on purpose: a non-numeric n2 must just be false, not an arithmetic error.
  if [ "$n2" -gt 0 ] 2>/dev/null && [[ "$a2" != 0 ]]; then
    avg="$a2"
    mn="$m2"
    n="$n2"
  fi
}

compute_fps() {
  local points="$OUT/$STAMP.hudpts"
  extract_hud_points "$points"
  summarize_hud_points "$points"
  if [[ -s "$points.flag" ]]; then
    wined3d_fps_fallback
  fi
  rm -f "$points" "$points.flag"
}

# Prints the summary line and appends it to results.tsv.
report_result() {
  local rssmax
  rssmax=$(sort -n "$OUT/$STAMP.rss" 2>/dev/null | tail -1)
  awk -v d="$(date +%F)" -v game="$GAME" -v tag="$TAG" -v avg="$avg" -v mn="$mn" -v n="$n" -v rss="${rssmax:-0}" \
    -v t0="$T0" -v t1="$T1" -v c0="$C0" -v c1="$C1" -v busy="$BUSY" 'BEGIN {
    wall = t1 - t0; cpu = wall ? (c1 - c0) / wall * 100 : 0
    printf "%s\t%s\t%s\t%s\tmin=%.1f\tft_ms=%.1f\tcpu_pct=%.0f\trss_mb=%.0f\tsamples=%d\tbuild_load=%s\n", d, game, tag,
      (avg + 0 ? sprintf("fps=%.1f", avg) : "fps=NA(display asleep?)"), mn, (avg + 0 ? 1000 / avg : 0), cpu, rss / 1024, n, busy
  }' | tee -a "$OUT/results.tsv"
}

main() {
  resolve_game
  prepare_run
  start_processes
  trap cleanup EXIT
  wait_for_game
  measure
  compute_fps
  report_result
}

main "$@"
