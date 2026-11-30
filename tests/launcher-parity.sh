#!/bin/bash
# Parity harness: runs the Python launcher (launcher/gluon) and the native Swift launcher
# (components/launcher, product `gluon`) in GLUON_DRY_RUN=1 mode over a matrix and diffs stdout, stderr and the
# exit code. Dry-run prints the final environment (GLUON_/WINE/DXMT_/DYLD_/STEAM_/NOTPROTON_/VK_/MTL_ keys,
# sorted), the command line, the cwd, the log file and the prefix actions the launcher WOULD perform; it executes
# and modifies nothing. Everything lives in a temp tree (fake runtime, fake games, fake HOME); nothing outside it
# is touched.
#
# Usage: tests/launcher-parity.sh [--keep]      (GLUON_SWIFT_BIN=<path to the swift gluon> skips the build)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KEEP=0; [ "${1:-}" = "--keep" ] && KEEP=1
SWIFT_BIN="${GLUON_SWIFT_BIN:-}"
if [ -z "$SWIFT_BIN" ]; then
  (cd "$ROOT/components/launcher" && swift build -c release --arch arm64 >&2) || { echo "swift build failed" >&2; exit 2; }
  SWIFT_BIN="$(cd "$ROOT/components/launcher" && swift build -c release --arch arm64 --show-bin-path)/gluon"
fi
[ -x "$SWIFT_BIN" ] || { echo "no swift launcher at $SWIFT_BIN" >&2; exit 2; }

# Python interpreter for the reference launcher. /usr/bin/python3 is SIP-protected and strips DYLD_* variables from
# its environment, so a staged (non-system) Python is preferred; DYLD_* presets are only tested with one.
PY="${GLUON_PYTHON:-}"
[ -n "$PY" ] || for c in "$ROOT/build/runtime-stage/runtime/python/bin/python3" "$ROOT/dist/gluon/python/bin/python3"; do [ -x "$c" ] && { PY="$c"; break; }; done
DYLD_OK=1; DYLD_OPTS="DYLD_FALLBACK_LIBRARY_PATH=/x DYLD_FALLBACK_FRAMEWORK_PATH=/y"
[ -n "$PY" ] || { PY=/usr/bin/python3; DYLD_OK=0; DYLD_OPTS=""; }

T="$(mktemp -d "${TMPDIR:-/tmp}/gluon-parity.XXXXXX")"
[ "$KEEP" = 1 ] || trap 'rm -rf "$T"' EXIT
H="$T/home"; mkdir -p "$H"

# --- fake runtimes (cx, upstream), each with both launchers side by side so ROOT is identical ------------------------
mkrt() { # name variant [no-vk]
  local rt="$T/rt-$1" f
  mkdir -p "$rt/share/gluon" "$rt/bin" "$rt/lib/dxmt" "$rt/lib/wined3d" "$rt/lib/dxvk/x64" "$rt/lib/dxvk/x32" \
    "$rt/lib/vkd3d-proton/x64" "$rt/lib/vkd3d-proton/x86" "$rt/lib/wine/x86_64-windows" "$rt/lib/wine/i386-windows"
  echo "$2" >"$rt/share/gluon/variant"
  [ "$2" = cx ] && : # variant file present for both
  for f in libgluon_overlay_shim.dylib libgluon_overlay_glfix.dylib wine/x86_64-windows/gluon_bridge.exe; do : >"$rt/lib/$f"; done
  for f in d3d11 d3d10core dxgi winemetal; do : >"$rt/lib/dxmt/$f.dll"; done
  mkdir -p "$rt/lib/dxmt/x64" "$rt/lib/dxmt/x32"; for f in d3d11 d3d10core dxgi winemetal; do : >"$rt/lib/dxmt/x64/$f.dll"; : >"$rt/lib/dxmt/x32/$f.dll"; done
  for f in d3d11 d3d10core dxgi d3d9; do : >"$rt/lib/dxvk/x64/$f.dll"; : >"$rt/lib/dxvk/x32/$f.dll"; done
  for f in d3d12 d3d12core; do : >"$rt/lib/vkd3d-proton/x64/$f.dll"; : >"$rt/lib/vkd3d-proton/x86/$f.dll"; done
  mkdir -p "$rt/lib/wine/x64" "$rt/lib/wine/x32"
  for f in lsteamclient steamclient64 steamclient; do : >"$rt/lib/wine/x64/$f.dll"; : >"$rt/lib/wine/x32/$f.dll"; : >"$rt/lib/wine/x86_64-windows/$f.dll"; : >"$rt/lib/wine/i386-windows/$f.dll"; done
  mkdir -p "$rt/lib/gptk/wine" "$rt/lib/gptk/external"
  mkdir -p "$rt/lib/vulkan"; echo '{}' >"$rt/lib/vulkan/kosmickrisp_icd.json"
  cp "$ROOT/launcher/gluon" "$rt/gluon.py"
  cp "$SWIFT_BIN" "$rt/gluon"
}
mkrt cx cx; mkrt up upstream
# a runtime without GPTK and Vulkan, and one with MoltenVK only
mkrt nogptk cx; rm -rf "$T/rt-nogptk/lib/gptk" "$T/rt-nogptk/lib/vulkan"
mkrt molten cx; rm -rf "$T/rt-molten/lib/vulkan"; : >"$T/rt-molten/lib/libMoltenVK.dylib"
mkdir -p "$T/gptk-ext/wine" "$T/gptk-ext/external"

# --- fake Steam, games, prefixes --------------------------------------------------------------------------------------
STEAMMAC="$H/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS"
mkdir -p "$STEAMMAC"; : >"$STEAMMAC/steamclient.dylib"
mkdir -p "$T/other-steam"; : >"$T/other-steam/steamclient.dylib"; mkdir -p "$T/GluonSteamHome"
G="$T/steam/steamapps/common"
mkdir -p "$G/Witcher3/bin/x64_dx12" "$G/Witcher3/bin/x64" "$G/Plain" "$G/Dx12Game/Engine" "$G/UeGame/Game/Config" "$G/dx12-dir"
: >"$G/Witcher3/REDprelauncher.exe"; : >"$G/Witcher3/REDlauncher.exe"; : >"$G/Witcher3/bin/x64_dx12/witcher3.exe"; : >"$G/Witcher3/bin/x64/witcher3.exe"
: >"$G/Plain/game.exe"; : >"$G/Dx12Game/game.exe"; : >"$G/Dx12Game/Engine/D3D12Core.dll"
: >"$G/UeGame/Game.exe"; printf '[/Script/Engine.RendererSettings]\r\nDefaultGraphicsRHI = DefaultGraphicsRHI_DX12\r\n' >"$G/UeGame/Game/Config/DefaultEngine.ini"
: >"$G/dx12-dir/game.exe"
mkdir -p "$G/Witcher4/bin/x64"; : >"$G/Witcher4/REDprelauncher.exe"; : >"$G/Witcher4/bin/x64/witcher3.exe"   # only the x64 candidate
mkdir -p "$T/space dir"; : >"$T/space dir/My Game.exe"

PFX="$T/prefixes"; mkdir -p "$PFX"
mkpfx() { mkdir -p "$PFX/$1/pfx/drive_c/windows/system32" "$PFX/$1/pfx/drive_c/windows/syswow64" "$PFX/$1/pfx/drive_c/users"; }
mkpfx fresh0   # no users dir content
mkpfx old;    mkdir -p "$PFX/old/pfx/drive_c/users/steamuser/Documents" && echo a >"$PFX/old/pfx/drive_c/users/steamuser/Documents/x.sav" && ln -s steamuser "$PFX/old/pfx/drive_c/users/crossover"
mkpfx both;   mkdir -p "$PFX/both/pfx/drive_c/users/steamuser/Saved Games" "$PFX/both/pfx/drive_c/users/crossover/Saved Games" && echo a >"$PFX/both/pfx/drive_c/users/steamuser/Saved Games/a" && echo b >"$PFX/both/pfx/drive_c/users/crossover/Saved Games/a" && echo c >"$PFX/both/pfx/drive_c/users/steamuser/only.txt"
mkpfx newlay; mkdir -p "$PFX/newlay/pfx/drive_c/users/crossover" && ln -s crossover "$PFX/newlay/pfx/drive_c/users/steamuser"
mkpfx legacy; mkdir -p "$PFX/legacy/pfx/drive_c/users/crossover/My Documents/Sub" "$PFX/legacy/pfx/drive_c/users/crossover/Documents/Sub" "$PFX/legacy/pfx/drive_c/users/crossover/Application Data" && echo n >"$PFX/legacy/pfx/drive_c/users/crossover/My Documents/Sub/f" && echo o >"$PFX/legacy/pfx/drive_c/users/crossover/Documents/Sub/f" && echo p >"$PFX/legacy/pfx/drive_c/users/crossover/My Documents/g" && ln -s steam "$PFX/legacy/pfx/drive_c/users/steamuser" 2>/dev/null
mkpfx shell;  mkdir -p "$PFX/shell/pfx/drive_c/users/crossover/AppData" "$T/machome/Documents" "$T/machome/Music" && ln -s "$T/machome/Documents" "$PFX/shell/pfx/drive_c/users/crossover/Documents" && ln -s "$T/machome/Music" "$PFX/shell/pfx/drive_c/users/crossover/Music" && ln -s steamuser/x "$PFX/shell/pfx/drive_c/users/crossover/AppData/Local" && ln -s crossover "$PFX/shell/pfx/drive_c/users/steamuser"
mkpfx upuser; mkdir -p "$PFX/upuser/pfx/drive_c/users/tester" "$PFX/upuser/pfx/drive_c/users/crossover/X" && ln -s tester "$PFX/upuser/pfx/drive_c/users/steamuser"
mkpfx regd;   mkdir -p "$PFX/regd/pfx/drive_c/users/crossover" && ln -s crossover "$PFX/regd/pfx/drive_c/users/steamuser" && printf '"SteamClientDll64"="x"\n' >"$PFX/regd/pfx/user.reg"
mkdir -p "$PFX/nodrive/pfx"   # prefix dir without drive_c: wineboot

# --- runner ---------------------------------------------------------------------------------------------------------------
n=0; bad=0; FAILS=""
# run <name> <runtime> [VAR=val ...] -- <verb> [args...]
run() {
  local name="$1" rt="$T/rt-$2"; shift 2
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done; shift
  n=$((n+1))
  local o="$T/out/$n"; mkdir -p "$o"
  env -i HOME="$H" USER=tester PATH=/usr/bin:/bin GLUON_DRY_RUN=1 ${envs[@]+"${envs[@]}"} "$PY" -I -B "$rt/gluon.py" "$@" >"$o/py.out" 2>"$o/py.err"; echo $? >"$o/py.rc"
  env -i HOME="$H" USER=tester PATH=/usr/bin:/bin GLUON_DRY_RUN=1 ${envs[@]+"${envs[@]}"} "$rt/gluon" "$@" >"$o/sw.out" 2>"$o/sw.err"; echo $? >"$o/sw.rc"
  if cmp -s "$o/py.out" "$o/sw.out" && cmp -s "$o/py.err" "$o/sw.err" && cmp -s "$o/py.rc" "$o/sw.rc"; then :; else
    bad=$((bad+1)); FAILS="$FAILS\n  #$n $name"
    echo "DIFF #$n $name"; diff "$o/py.out" "$o/sw.out" | head -8; diff "$o/py.err" "$o/sw.err" | head -4; diff "$o/py.rc" "$o/sw.rc"
  fi
}

APPS="292030 990080 845070 424840 275390 424242 none"
for variant in cx up; do
  for app in $APPS; do
    for ins in none ins; do
      A=(); [ "$app" != none ] && A+=("SteamAppId=$app") || A+=("SteamGameId=77")
      [ "$ins" = ins ] && A+=("STEAM_DYLD_INSERT_LIBRARIES=/steam/gameoverlayrenderer.dylib")
      exe="$G/Plain/game.exe"; [ "$app" = 292030 ] && exe="$G/Witcher3/REDprelauncher.exe"
      for verb in waitforexitandrun run runinprefix; do
        run "$variant/$app/$ins/$verb" "$variant" "${A[@]}" STEAM_COMPAT_DATA_PATH="$PFX/fresh0" STEAM_COMPAT_CLIENT_INSTALL_PATH="$STEAMMAC" -- "$verb" "$exe" -foo "bar baz"
      done
    done
  done
done
# exe_replace variants (292030)
for exe in "$G/Witcher3/REDlauncher.exe" "$G/Witcher3/bin/x64_dx12/witcher3.exe" "$G/Witcher4/REDprelauncher.exe" "$G/Witcher3/REDPRELAUNCHER.EXE"; do
  run "exe_replace $(basename "$exe")" cx SteamAppId=292030 STEAM_COMPAT_DATA_PATH="$PFX/fresh0" -- waitforexitandrun "$exe" -x
  run "exe_replace $(basename "$exe") run" cx SteamAppId=292030 STEAM_COMPAT_DATA_PATH="$PFX/fresh0" -- run "$exe" -x
done
run "exe_replace relative" cx SteamAppId=292030 -- run REDprelauncher.exe
run "exe_replace noquirks" cx SteamAppId=292030 GLUON_NO_QUIRKS=1 -- waitforexitandrun "$G/Witcher3/REDprelauncher.exe"
run "exe_replace SteamGameId" cx SteamGameId=292030 -- waitforexitandrun "$G/Witcher3/REDprelauncher.exe"
run "exe_replace missing" cx SteamAppId=292030 -- waitforexitandrun /nonexistent/REDprelauncher.exe a b
run "exe_replace backslash" cx SteamAppId=292030 -- waitforexitandrun 'C:\games\REDprelauncher.exe'
run "no args" cx SteamAppId=292030 -- waitforexitandrun
# misc verbs
run "getcompatpath" cx -- getcompatpath "/some/path with space"
run "getcompatpath noarg" cx -- getcompatpath
run "getnativepath" cx -- getnativepath 'C:\x'
run "unknown verb" cx -- frobnicate a
run "no verb" cx --
# option matrix
base=(SteamAppId=845070 STEAM_COMPAT_DATA_PATH="$PFX/fresh0" STEAM_DYLD_INSERT_LIBRARIES=/o.dylib)
for opt in GLUON_LOG=1 GLUON_LOG=2 GLUON_LOG=7 GLUON_LOG= WINEDEBUG=+loaddll WINEDEBUG= GLUON_MSYNC=0 GLUON_MSYNC=1 WINEMSYNC=0 GLUON_NO_QUIRKS=1 GLUON_NO_QUIRKS=0 \
  GLUON_NO_OVERLAY_SHIM=1 GLUON_OVERLAY_GLFIX=0 GLUON_OVERLAY_GLFIX=1 NOTPROTON_OVERLAY_SHIM=/custom.dylib GLUON_ARCH=fex GLUON_ARCH=rosetta \
  GLUON_D3D9=dxvk GLUON_D3D9=DXVK GLUON_D3D11=dxvk GLUON_D3D11=wined3d GLUON_D3D11=d3dmetal GLUON_D3D11=bogus GLUON_D3D12=vkd3d GLUON_D3D12=wined3d GLUON_D3D12=d3dmetal \
  "GLUON_D3D9=dxvk GLUON_D3D11=dxvk GLUON_D3D12=vkd3d" GLUON_LOG_FILE=/tmp/x.log "WINEDLLPATH=/a:/b" "WINEDLLOVERRIDES=winedbg.exe=e;foo=n" "WINEDLLOVERRIDES=foo=n" \
  $DYLD_OPTS "STEAM_COMPAT_CLIENT_INSTALL_PATH=$T/other-steam" "STEAM_COMPAT_CLIENT_INSTALL_PATH=$T/nonexistent" \
  "STEAM_COMPAT_CLIENT_INSTALL_PATH=$T/GluonSteamHome" "GLUON_GPTK_DIR=$T/gptk-ext" "GLUON_GPTK_DIR=$T/nonexistent" GLUON_STEAM_PATH="$T/other-steam" \
  "STEAM_DYLD_INSERT_LIBRARIES=" DXMT_LOG_LEVEL=info DXMT_SHADER_CACHE_PATH=/c VK_ICD_FILENAMES=/v MTL_HUD_ENABLED=1 STEAM_FOO=1 USER=other LOGNAME=lg; do
  for rt in cx up nogptk molten; do
    for verb in waitforexitandrun run; do
      run "opt $opt rt=$rt $verb" "$rt" "${base[@]}" $opt -- "$verb" "$G/Plain/game.exe"
    done
  done
done
# D3D12 detection (name based) and explicit overrides
for g in Dx12Game/game.exe UeGame/Game.exe dx12-dir/game.exe Plain/game.exe; do
  for opt in "" GLUON_D3D11=dxmt GLUON_NO_QUIRKS=1; do
    for rt in cx up nogptk; do
      run "d3d12 $g $opt rt=$rt" "$rt" SteamAppId=555 STEAM_COMPAT_DATA_PATH="$PFX/fresh0" $opt -- waitforexitandrun "$G/$g"
    done
  done
done
run "relative exe" cx SteamAppId=555 -- run ../steam/steamapps/common/Plain/game.exe
run "exe with spaces" cx SteamAppId=555 -- run "$T/space dir/My Game.exe" "a b"
run "exe missing" cx SteamAppId=555 -- run /nonexistent/game.exe
# prefix fixtures (read-only: dry-run lists the migrations it would do)
for p in fresh0 old both newlay legacy shell upuser regd nodrive nonexistent; do
  for rt in cx up; do
    for d in "" "GLUON_D3D11=dxvk GLUON_D3D9=dxvk GLUON_D3D12=vkd3d"; do
      for usr in tester crossover; do
        run "prefix $p rt=$rt $d user=$usr" "$rt" SteamAppId=845070 STEAM_COMPAT_DATA_PATH="$PFX/$p" USER=$usr $d -- waitforexitandrun "$G/Plain/game.exe"
      done
    done
  done
done
# settings.json (written by Gluon.app) supplies DEFAULTS; explicit environment variables win
mkset() { mkdir -p "$T/as-$1"; printf '%s' "$2" >"$T/as-$1/settings.json"; }
mkset off '{"overlayShim": false, "msync": false, "verboseLogging": true}'
mkset on '{"overlayShim": true, "msync": true, "verboseLogging": false}'
mkset partial '{"msync": false}'
mkset badjson '{"msync": false,'
mkset types '{"overlayShim": "no", "msync": 0, "verboseLogging": 1}'
mkset array '[1, 2]'
mkset extra '{"overlayShim": false, "unknown": true}'
mkdir -p "$T/as-empty"
mkdir -p "$T/home2/Library/Application Support/gluon"; printf '{"msync": false, "verboseLogging": true}' >"$T/home2/Library/Application Support/gluon/settings.json"
for s in off on partial badjson types array extra empty missing; do
  for rt in cx up; do
    for opt in "" GLUON_MSYNC=1 GLUON_LOG=2 GLUON_LOG= WINEDEBUG=+x WINEMSYNC=0 GLUON_NO_OVERLAY_SHIM= NOTPROTON_OVERLAY_SHIM=/custom.dylib; do
      run "settings $s rt=$rt $opt" "$rt" "${base[@]}" GLUON_APP_SUPPORT="$T/as-$s" $opt -- waitforexitandrun "$G/Plain/game.exe"
    done
  done
done
run "settings via HOME" cx "${base[@]}" HOME="$T/home2" -- waitforexitandrun "$G/Plain/game.exe"
run "settings via HOME, empty GLUON_APP_SUPPORT" cx "${base[@]}" HOME="$T/home2" GLUON_APP_SUPPORT= -- run "$G/Plain/game.exe"
run "settings via HOME, env wins" cx "${base[@]}" HOME="$T/home2" GLUON_MSYNC=1 GLUON_LOG=2 -- run "$G/Plain/game.exe"
run "no compat path" cx SteamAppId=845070 -- waitforexitandrun "$G/Plain/game.exe"
run "empty compat path" cx SteamAppId=845070 STEAM_COMPAT_DATA_PATH= -- waitforexitandrun "$G/Plain/game.exe"
run "steam path via realpath symlink" cx SteamAppId=845070 STEAM_COMPAT_DATA_PATH="$PFX/regd" STEAM_COMPAT_CLIENT_INSTALL_PATH="$T/GluonSteamHome" -- run "$G/Plain/game.exe"
ln -s "$T/other-steam" "$T/steamlink"
run "steam path symlink" cx SteamAppId=845070 STEAM_COMPAT_DATA_PATH="$PFX/fresh0" STEAM_COMPAT_CLIENT_INSTALL_PATH="$T/steamlink" -- run "$G/Plain/game.exe"

echo "python: $PY (DYLD presets tested: $DYLD_OK)"
echo "launcher parity: $n cases, $bad differing"
[ "$bad" = 0 ] || { printf 'FAIL:%b\n' "$FAILS"; [ "$KEEP" = 1 ] && echo "outputs kept in $T/out"; exit 1; }
echo "PASS: Python and Swift launchers produce identical dry-run output"
