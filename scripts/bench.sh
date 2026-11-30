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
python3 -I - "$OUT/$STAMP.hud" "$OUT/$STAMP.out" "$OUT/$STAMP.rss" "$T0" "$T1" "$C0" "$C1" "$GAME" "$TAG" "$busy" "$mark" <<'PY' | tee -a "$OUT/results.tsv"
import sys,re,datetime
hud,out,rss,t0,t1,c0,c1,game,tag,busy,mark=sys.argv[1:]
pts=[]
for l in open(hud,errors="ignore"):
    m=re.match(r"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+).*metal-HUD: (\d+),",l)
    if m and m.group(1)>=mark:
        t=datetime.datetime.strptime(m.group(1),"%Y-%m-%d %H:%M:%S.%f").timestamp()
        pts.append((t,int(m.group(2))))
# one log line is emitted per process/log path; keep first per frame counter value
seen={};
for t,f in pts: seen.setdefault(f,t)
pts=sorted((t,f) for f,t in seen.items())
fps=[]
for (ta,fa),(tb,fb) in zip(pts,pts[1:]):
    if tb>ta and fb>=fa: fps.append((fb-fa)/(tb-ta))
avg=(pts[-1][1]-pts[0][1])/(pts[-1][0]-pts[0][0]) if len(pts)>1 else 0
mn=min(fps) if fps else 0
if not fps:  # wined3d fps channel fallback: "approx 61.20fps" every 1.5 s, take the last DURATION worth
    v=[]  # game stdout can interleave on the same line, so search anywhere and skip unparsable values
    for x in re.findall(r"approx (\d+(?:\.\d+)?)fps",open(out,errors="ignore").read()):
        try: v.append(float(x))
        except ValueError: pass
    v=v[-max(1,int((int(t1)-int(t0))/1.5)):]
    if v: avg=sum(v)/len(v); mn=min(v); pts=v
rs=[int(x) for x in open(rss).read().split()]
wall=int(t1)-int(t0); cpu=(float(c1)-float(c0))/wall*100 if wall else 0
print("\t".join(map(str,[datetime.date.today(),game,tag,("fps=%.1f"%avg if avg else "fps=NA(display asleep?)"),"min=%.1f"%mn,"ft_ms=%.1f"%(1000/avg if avg else 0),"cpu_pct=%.0f"%cpu,"rss_mb=%.0f"%(max(rs)/1024 if rs else 0),"samples=%d"%len(pts),"build_load=%s"%busy])))
PY
