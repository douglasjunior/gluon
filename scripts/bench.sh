#!/bin/bash
# Gluon benchmark harness: launches a game through the Steam-style `gluon waitforexitandrun`
# path, waits for warm-up, then measures FPS (Apple Metal HUD logging), CPU% and RSS.
#
# Usage: scripts/bench.sh <captain-spirit|little-nightmares|guacamelee|witcher3|appid:relative/exe> [tag]
# Env:   WARMUP=60 DURATION=40 (seconds), any GLUON_* / DXMT_* / WINE* variable is passed through.
#        BENCH_SERIES=1 (wined3d +fps only) also writes mean fps per 10 s to build/bench/<stamp>.series.
#        BENCH_STEAM_OVERLAY=1 injects Valve's overlay like Steam does (STEAM_DYLD_INSERT_LIBRARIES = steamloader +
#        gameoverlayrenderer from Steam.AppBundle), so overlay A/B runs are reproducible without Steam.
# Output: one summary line on stdout, appended to build/bench/results.tsv; raw data in build/bench/.
#
# FPS source: MTL_HUD_ENABLED=1 + MTL_HUD_LOG_ENABLED=1 make libMTLHud emit os_log lines
# "metal-HUD: <frame>,<...>" about once per second (subsystem com.apple.metal.hud, category Logging).
# <frame> is a cumulative presented-frame counter; FPS = delta frames / delta time.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ST="${STEAM_ROOT:-$HOME/Library/Application Support/Steam}"
GAME="${1:?usage: bench.sh <game> [tag]}"; TAG="${2:-run}"
WARMUP="${WARMUP:-60}"; DURATION="${DURATION:-40}"
case "$GAME" in
  captain-spirit)    APPID=845070; EXE="steamapps/common/CaptainSpirit/CaptainSpirit/Binaries/Win64/CaptainSpirit-Win64-Shipping.exe";;
  little-nightmares) APPID=424840; EXE="steamapps/common/Little Nightmares/Atlas/Binaries/Win64/LittleNightmares.exe";;
  guacamelee)        APPID=275390; : "${WINEDEBUG:=-all,+fps}";   # D3D9/GL: no Metal HUD, use wined3d's fps channel
                      EXE="steamapps/common/DrinkBox_Game4/Game.exe";;
  witcher3)          APPID=292030; EXE="steamapps/common/The Witcher 3/bin/x64/witcher3.exe"
                      [ -e "$ST/$EXE" ] || EXE="steamapps/common/The Witcher 3/bin/x64_dx12/witcher3.exe";;
  *:*)               APPID="${GAME%%:*}"; EXE="${GAME#*:}";;
  *) echo "unknown game $GAME" >&2; exit 2;;
esac; [ -n "${WINEDEBUG:-}" ] && export WINEDEBUG
OUT="$ROOT/build/bench"; mkdir -p "$OUT"
DIST="${GLUON_DIST:-$ROOT/dist/gluon}"; CROOT="${BENCH_COMPAT_ROOT:-$ST/steamapps/compatdata}"
BASE="$(basename "$EXE")"; PFX="$CROOT/$APPID/pfx"
STAMP="$(date +%H%M%S)-$GAME-$TAG"
if pgrep -f "$BASE" >/dev/null; then echo "bench: $BASE already running, aborting" >&2; exit 3; fi
busy=$(pgrep -f "make|clang" | wc -l | tr -d ' ')
cputime() { ps -o cputime= -p "$1" 2>/dev/null | awk -F'[:]' '{s=0; for(i=1;i<=NF;i++) s=s*60+$i; print s}'; }

cd "$ST/$(dirname "$EXE")" || exit 1
# Presents stall (no HUD frames) while the display sleeps: wake it and keep it awake for the run.
caffeinate -d -u -t $((WARMUP + DURATION + 150)) &
CAFFPID=$!
/usr/bin/log stream --style compact --predicate 'eventMessage CONTAINS "metal-HUD:" AND subsystem == "com.apple.metal.hud"' >"$OUT/$STAMP.hud" 2>&1 &
LOGPID=$!
OVL=()
if [ "${BENCH_STEAM_OVERLAY:-0}" = 1 ]; then
  SM="$ST/Steam.AppBundle/Steam/Contents/MacOS"
  OVL=("STEAM_DYLD_INSERT_LIBRARIES=$SM/steamloader.dylib:$SM/gameoverlayrenderer.dylib${BENCH_EXTRA_INSERT:+:$BENCH_EXTRA_INSERT}" "STEAM_COMPAT_APP_ID=$APPID")
fi
env ${OVL[@]+"${OVL[@]}"} STEAM_COMPAT_DATA_PATH="$CROOT/$APPID" STEAM_COMPAT_CLIENT_INSTALL_PATH="$ST" \
    SteamAppId="$APPID" SteamGameId="$APPID" MTL_HUD_ENABLED=1 MTL_HUD_LOG_ENABLED=1 \
    GLUON_LOG_FILE="$OUT/$STAMP.out" "$DIST/gluon" waitforexitandrun "./$BASE" >"$OUT/$STAMP.out" 2>&1 &
LPID=$!
cleanup() {
  [ -n "${GPID:-}" ] && kill "$GPID" 2>/dev/null
  kill "$LPID" "$LOGPID" "$CAFFPID" 2>/dev/null
  WINEPREFIX="$PFX" "$DIST/bin/wineserver" -k 2>/dev/null
  sleep 2
}
trap cleanup EXIT

# Wait for the game process (up to 120 s), then warm up.
for _ in $(seq 120); do GPID=$(pgrep -f "^\./$BASE" | head -1); [ -n "$GPID" ] && break; sleep 1; done
[ -z "${GPID:-}" ] && { echo "bench: game process never started" >&2; exit 4; }
sleep "$WARMUP"
kill -0 "$GPID" 2>/dev/null || { echo "bench: game exited during warm-up" >&2; exit 5; }
T0=$(date +%s); C0=$(cputime "$GPID"); : >"$OUT/$STAMP.rss"
mark=$(date '+%Y-%m-%d %H:%M:%S')
while [ $(( $(date +%s) - T0 )) -lt "$DURATION" ]; do
  ps -o rss= -p "$GPID" >>"$OUT/$STAMP.rss"; sleep 2
  if [ "${BENCH_SERIES:-0}" = 1 ] && [ $(( $(date +%s) - ${SLAST:-$T0} )) -ge 10 ]; then  # per-10 s fps (wined3d +fps)
    SLAST=$(date +%s)
    grep -ao "approx [0-9.]*fps" "$OUT/$STAMP.out" | awk -v n="${SN:-0}" -v t="$((SLAST-T0))" \
      'NR>n{s+=$2;c++} END{printf "t=%d fps=%.1f n=%d\n",t,(c?s/c:0),c}' | tee -a "$OUT/$STAMP.series"
    SN=$(grep -ao "approx [0-9.]*fps" "$OUT/$STAMP.out" | wc -l | tr -d ' ')
  fi
done
T1=$(date +%s); C1=$(cputime "$GPID")
sleep 2
# Summary (awk; no Python needed). Metal HUD lines: "<date> <time>.<frac> ... metal-HUD: <frame>,". The timestamps are only
# subtracted, so they are converted with plain civil-date arithmetic. One log line is emitted per process/log path: keep
# the first one per frame counter value.
HUDPTS="$OUT/$STAMP.hudpts"
awk -v mark="$mark" '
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
  }' "$OUT/$STAMP.hud" 2>/dev/null | sort -n -k1,1 -k2,2n >"$HUDPTS"
read -r avg mn n < <(awk '
  { t[NR] = $1; f[NR] = $2 }
  END {
    mn = 0; k = 0
    for (i = 2; i <= NR; i++) if (t[i] > t[i-1] && f[i] >= f[i-1]) { v = (f[i] - f[i-1]) / (t[i] - t[i-1]); if (!k++ || v < mn) mn = v }
    avg = (NR > 1 && t[NR] > t[1]) ? (f[NR] - f[1]) / (t[NR] - t[1]) : 0
    printf "%s %s %d\n", avg, (k ? mn : 0), NR
    if (k == 0) print "NOFPS" > "/dev/stderr"
  }' "$HUDPTS" 2>"$HUDPTS.flag")
if [ -s "$HUDPTS.flag" ]; then  # wined3d fps channel fallback: "approx 61.20fps" every 1.5 s, take the last DURATION worth
  # (game stdout can interleave on the same line, so search anywhere)
  keep=$(( ($T1 - $T0) * 2 / 3 )); [ "$keep" -ge 1 ] || keep=1
  read -r a2 m2 n2 < <(grep -aoE 'approx [0-9]+(\.[0-9]+)?fps' "$OUT/$STAMP.out" | sed -E 's/approx ([0-9.]+)fps/\1/' | tail -n "$keep" \
    | awk '{ s += $1; if (NR == 1 || $1 < m) m = $1 } END { if (NR) printf "%s %s %d\n", s / NR, m, NR; else print "0 0 " n0 }' n0="$n")
  if [ "$n2" -gt 0 ] 2>/dev/null && [ "$a2" != 0 ]; then avg="$a2"; mn="$m2"; n="$n2"; fi
fi
rm -f "$HUDPTS" "$HUDPTS.flag"
rssmax=$(sort -n "$OUT/$STAMP.rss" 2>/dev/null | tail -1)
awk -v d="$(date +%F)" -v game="$GAME" -v tag="$TAG" -v avg="$avg" -v mn="$mn" -v n="$n" -v rss="${rssmax:-0}" \
    -v t0="$T0" -v t1="$T1" -v c0="$C0" -v c1="$C1" -v busy="$busy" 'BEGIN {
  wall = t1 - t0; cpu = wall ? (c1 - c0) / wall * 100 : 0
  printf "%s\t%s\t%s\t%s\tmin=%.1f\tft_ms=%.1f\tcpu_pct=%.0f\trss_mb=%.0f\tsamples=%d\tbuild_load=%s\n", d, game, tag,
    (avg + 0 ? sprintf("fps=%.1f", avg) : "fps=NA(display asleep?)"), mn, (avg + 0 ? 1000 / avg : 0), cpu, rss / 1024, n, busy
}' | tee -a "$OUT/results.tsv"
