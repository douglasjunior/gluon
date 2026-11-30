#!/bin/bash
# Stages a self-contained, relocatable Gluon runtime from a built dist/gluon, for Gluon.app/Contents/Resources/runtime/.
#
# Usage: ./scripts/stage-runtime.sh [--src <dist dir>] [--out <runtime dir>] [--no-strip] [--keep-dev-tools] [--swift-launcher] [--help]
#   --src   built tree to stage (default dist/gluon; never modified)
#   --out   output runtime directory (default build/runtime-stage/runtime; removed first)
#   --no-strip         keep debug info / local symbols (default: strip Mach-O and PE debug info)
#   --keep-dev-tools   keep winegcc/widl/wrc/... in bin/ (default: only wine + wineserver)
#   --swift-launcher   build components/launcher (release, arm64) and install the native `gluon` and
#                      scripts/steam-compat-map binaries instead of the Python launcher; the embedded Python is then omitted
#
# What it does (all reproducible, nothing is installed on the host):
#   1. copies the tree, leaving out the user's GPTK (never redistributed), headers, static/import libs, man pages,
#      Wine's developer tools and __pycache__;
#   2. makes every Mach-O relocatable: no absolute install names / dependencies outside /usr/lib and /System
#      (rewritten to @rpath / @loader_path), duplicate dylib copies become symlinks; fails if anything is left;
#   3. embeds python-build-standalone (pinned below and in deps.lock, sha256-verified, aarch64 only), trimmed;
#   4. installs the launcher as gluon.py plus a POSIX sh entry point `gluon` that runs the embedded Python, and the
#      Steam/GPTK helper scripts under scripts/ (they take the runtime location from their own path);
#   5. strips Mach-O (strip -S/-x) and PE debug info (mingw strip --strip-debug, if available), ad-hoc re-signs;
#   6. writes share/gluon/staged (marker: GPTK is then imported to ~/Library/Application Support/gluon/gptk) and the
#      license files.
# Needs only macOS base tools (+ optional Homebrew mingw strip, a build-time tool, for PE debug stripping).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/dist/gluon"
OUT="$ROOT/build/runtime-stage/runtime"
DO_STRIP=1 KEEP_DEV=0 SWIFT=0
while [ $# -gt 0 ]; do
  case "$1" in
    --help|-h) sed -n '2,24p' "$0"; exit 0 ;;
    --src) SRC="$2"; shift ;;
    --out) OUT="$2"; shift ;;
    --no-strip) DO_STRIP=0 ;;
    --keep-dev-tools) KEEP_DEV=1 ;;
    --swift-launcher) SWIFT=1 ;;
    *) echo "unknown argument: $1 (see --help)" >&2; exit 2 ;;
  esac
  shift
done
case "$SRC" in /*) ;; *) SRC="$PWD/$SRC" ;; esac
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac

# python-build-standalone (pinned; same values in deps.lock). aarch64 only: the launcher merely spawns
# `arch -x86_64 ... wine`, so the Python process architecture is irrelevant and Rosetta is needed for Wine anyway.
PY_TAG=20261124
PY_VER=3.13.18
PY_FILE="cpython-$PY_VER+$PY_TAG-aarch64-apple-darwin-install_only_stripped.tar.gz"
PY_URL="https://github.com/astral-sh/python-build-standalone/releases/download/$PY_TAG/cpython-$PY_VER%2B$PY_TAG-aarch64-apple-darwin-install_only_stripped.tar.gz"
PY_SHA=296f0903cccda15a5c9d3d8393cd2204718aeffd9b095a00f812d75c7b1c0967

DL="$ROOT/build/dl"
LOGS="$ROOT/build/logs"
log() { echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

[ -x "$SRC/bin/wine" ] || die "$SRC is not a built Gluon tree (no bin/wine); run ./scripts/build.sh"
[ -f "$ROOT/launcher/gluon" ] || die "launcher/gluon missing"
[ "$SWIFT" = 0 ] || [ -f "$ROOT/components/launcher/Package.swift" ] || die "components/launcher missing"
case "$OUT" in "$SRC"|"$SRC"/*|/|"$HOME") die "refusing to use $OUT as output directory" ;; esac
mkdir -p "$DL" "$LOGS"

# 0. Python download ------------------------------------------------------------------------------------------------
if [ "$SWIFT" = 0 ] && [ ! -f "$DL/$PY_FILE" ]; then
  log "Downloading python-build-standalone $PY_VER ($PY_TAG)"
  curl -fL -o "$DL/$PY_FILE.part" "$PY_URL" && mv "$DL/$PY_FILE.part" "$DL/$PY_FILE"
fi
[ "$SWIFT" = 1 ] || [ "$(shasum -a 256 "$DL/$PY_FILE" | cut -d' ' -f1)" = "$PY_SHA" ] || die "checksum mismatch for $DL/$PY_FILE"

# 1. Copy ---------------------------------------------------------------------------------------------------------
log "Copying $SRC -> $OUT"
rm -rf "$OUT"
mkdir -p "$OUT"
EXCL="--exclude=__pycache__ --exclude=.DS_Store --exclude=/include --exclude=/share/man --exclude=/lib/gptk
 --exclude=/lib/pkgconfig --exclude=*.a --exclude=/lib/wine/*/*.a --exclude=/python"
if [ "$KEEP_DEV" = 0 ]; then
  EXCL="$EXCL --exclude=/bin/widl --exclude=/bin/wrc --exclude=/bin/wmc --exclude=/bin/winebuild --exclude=/bin/winegcc
 --exclude=/bin/winecpp --exclude=/bin/wineg++ --exclude=/bin/winedump --exclude=/bin/winemaker --exclude=/bin/function_grep.pl"
fi
# shellcheck disable=SC2086
rsync -a $EXCL "$SRC/" "$OUT/"
# D3DMetal must never ship: fail loudly if anything of it slipped in.
[ -z "$(find "$OUT" \( -iname '*d3dmetal*' -o -iname 'libd3dshared*' \) -print | head -1)" ] || die "D3DMetal files found in the staged runtime"
# The vkd3d-proton installer script is not needed at runtime.
rm -f "$OUT/lib/vkd3d-proton/setup_vkd3d_proton.sh"

# 2. Relocatable Mach-O ---------------------------------------------------------------------------------------------
is_macho() { # file: Mach-O thin/fat magic
  case "$(head -c4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" in
    cffaedfe|cefaedfe|feedfacf|feedface|cafebabe|bebafeca) return 0 ;; *) return 1 ;; esac
}
macho_list="$ROOT/build/logs/stage-runtime-macho.txt"
find "$OUT" -path "$OUT/python" -prune -o -type f -perm -u+x -print | while read -r f; do
  is_macho "$f" && echo "$f"
done | sort >"$macho_list"
log "$(wc -l <"$macho_list" | tr -d ' ') Mach-O files to normalise"

# Duplicate copies of a versioned dylib (libnettle.8.dylib next to libnettle.8.10.dylib; build-gnutls.sh used to copy
# both) become symlinks, so a stale copy with build-dir paths cannot survive.
for pair in libnettle.8.dylib:libnettle.8.10.dylib libhogweed.6.dylib:libhogweed.6.10.dylib; do
  short="${pair%%:*}" full="${pair##*:}"
  if [ -f "$OUT/lib/$short" ] && [ ! -L "$OUT/lib/$short" ] && [ -f "$OUT/lib/$full" ]; then
    rm -f "$OUT/lib/$short"; ln -s "$full" "$OUT/lib/$short"
  fi
done

bad=0
while read -r f; do
  d="$(dirname "$f")"
  # install name: absolute -> @rpath/<basename>
  id="$(otool -D "$f" 2>/dev/null | sed -n 2p || true)"
  case "$id" in /*) log "  id $(basename "$f"): $id -> @rpath/$(basename "$f")"; install_name_tool -id "@rpath/$(basename "$f")" "$f" ;; esac
  # dependencies: absolute and not system -> @loader_path/<basename> when that sibling exists
  otool -L "$f" 2>/dev/null | sed -n 's/^[[:space:]]\([^ ]*\) (.*/\1/p' | sort -u | while read -r dep; do
    case "$dep" in /usr/lib/*|/System/*|@*) continue ;; esac
    if [ -e "$d/$(basename "$dep")" ]; then
      log "  dep $(basename "$f"): $dep -> @loader_path/$(basename "$dep")"
      install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$f"
    else
      echo "ERROR: $f depends on $dep" >&2; echo x >>"$ROOT/build/logs/stage-runtime.bad"
    fi
  done
done <"$macho_list"
[ ! -s "$ROOT/build/logs/stage-runtime.bad" ] || { rm -f "$ROOT/build/logs/stage-runtime.bad"; die "unresolvable absolute dependencies (see above)"; }
rm -f "$ROOT/build/logs/stage-runtime.bad"

# 3. Python (skipped with --swift-launcher) ---------------------------------------------------------------------------------------------------------
PYD="$OUT/python"
if [ "$SWIFT" = 0 ]; then
  log "Embedding Python $PY_VER"
  PYTMP="$ROOT/build/runtime-stage/python-extract"
  rm -rf "$PYTMP"; mkdir -p "$PYTMP"
  tar -xzf "$DL/$PY_FILE" -C "$PYTMP"
  PYD="$OUT/python"
  mv "$PYTMP/python" "$PYD"; rm -rf "$PYTMP"
  PYL="$PYD/lib/python3.13"
  # Trim: GUI/IDE/packaging/test/headers; the launcher uses only the stdlib core.
  rm -rf "$PYD/include" "$PYD/share" "$PYD/lib/pkgconfig" "$PYD/lib/libpython3.13.dylib" "$PYD/lib/tcl9" "$PYD/lib/tcl9.0" \
    "$PYD/lib/tk9.0" "$PYD/lib/itcl4.3.8" "$PYD/lib/thread3.0.6" "$PYD"/lib/libtcl* "$PYD"/lib/libtk* \
    "$PYL/idlelib" "$PYL/tkinter" "$PYL/turtledemo" "$PYL/turtle.py" "$PYL/ensurepip" "$PYL/site-packages" \
    "$PYL"/config-3.13-darwin "$PYL"/lib-dynload/_tkinter* "$PYL/pydoc_data" "$PYL/test" "$PYL"/lib2to3 \
    "$PYD"/bin/idle* "$PYD"/bin/pip* "$PYD"/bin/pydoc* "$PYD"/bin/python3-config "$PYD"/bin/python3.13-config
  find "$PYL" -type d \( -name test -o -name tests -o -name idle_test \) -prune -exec rm -rf {} +
  mkdir -p "$PYL/site-packages"
  # Pre-built bytecode stays (startup speed; the launcher runs with -B so the signed bundle is never written to).
  "$PYD/bin/python3" -I -c 'import json, re, shutil, subprocess, getpass, os, sys, time; print(sys.version)' >/dev/null \
    || die "embedded Python smoke test failed"
  mkdir -p "$OUT/share/licenses"
  cp -f "$PYL/LICENSE.txt" "$OUT/share/licenses/python-LICENSE.txt" 2>/dev/null || cp -f "$PYD/LICENSE.txt" "$OUT/share/licenses/python-LICENSE.txt" 2>/dev/null || true
fi

# 4. Entry points and helper scripts --------------------------------------------------------------------------------
mkdir -p "$OUT/scripts"
for s in install-steam.sh import-gptk.sh; do install -m 755 "$ROOT/scripts/$s" "$OUT/scripts/$s"; done
if [ "$SWIFT" = 1 ]; then
  log "Building the native launcher (components/launcher, release, arm64)"
  ( cd "$ROOT/components/launcher" && swift build -c release --arch arm64 >"$LOGS/stage-runtime-swift.log" 2>&1 ) \
    || { tail -n 20 "$LOGS/stage-runtime-swift.log"; die "swift build failed (see $LOGS/stage-runtime-swift.log)"; }
  SWBIN="$(cd "$ROOT/components/launcher" && swift build -c release --arch arm64 --show-bin-path)"
  install -m 755 "$SWBIN/gluon" "$OUT/gluon"
  install -m 755 "$SWBIN/steam-compat-map" "$OUT/scripts/steam-compat-map"
  printf '%s\n' "$OUT/gluon" "$OUT/scripts/steam-compat-map" >>"$macho_list"
else
  log "Installing gluon.py, entry point and scripts"
  install -m 644 "$ROOT/launcher/gluon" "$OUT/gluon.py"
  cat >"$OUT/gluon" <<'EOF'
#!/bin/sh
# Gluon entry point: Steam runs "<tool dir>/gluon <verb> ..." (toolmanifest.vdf: "/gluon %verb%").
# Starts the embedded Python (-I: ignore PYTHON* env and user site; -B: never write bytecode into the app bundle).
self="$0"
while [ -L "$self" ]; do
  t="$(readlink "$self")"
  case "$t" in /*) self="$t" ;; *) self="$(dirname "$self")/$t" ;; esac
done
here="$(cd "$(dirname "$self")" && pwd -P)"
exec "$here/python/bin/python3" -I -B "$here/gluon.py" "$@"
EOF
  chmod 755 "$OUT/gluon"
  install -m 644 "$ROOT/scripts/steam-compat-map.py" "$OUT/scripts/steam-compat-map.py"
  cat >"$OUT/scripts/steam-compat-map" <<'EOF'
#!/bin/sh
# Edits Steam's config.vdf compatibility mapping with the embedded Python (see steam-compat-map.py --help).
self="$0"
while [ -L "$self" ]; do
  t="$(readlink "$self")"
  case "$t" in /*) self="$t" ;; *) self="$(dirname "$self")/$t" ;; esac
done
here="$(cd "$(dirname "$self")" && pwd -P)"
exec "$here/../python/bin/python3" -I -B "$here/steam-compat-map.py" "$@"
EOF
  chmod 755 "$OUT/scripts/steam-compat-map"
fi

mkdir -p "$OUT/share/gluon" "$OUT/share/licenses"
{
  echo "staged $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "source $(basename "$SRC")"
  if [ "$SWIFT" = 1 ]; then echo "launcher swift"; else echo "launcher python"; echo "python $PY_VER+$PY_TAG aarch64"; fi
} >"$OUT/share/gluon/staged"
cp -f "$ROOT/LICENSE" "$OUT/share/licenses/gluon-LICENSE" 2>/dev/null || true
cp -f "$ROOT/docs/LICENSES.md" "$OUT/share/licenses/LICENSES.md" 2>/dev/null || true

# 5. Strip ----------------------------------------------------------------------------------------------------------
if [ "$DO_STRIP" = 1 ]; then
  log "Stripping Mach-O (debug info; local symbols too, except in Gluon's own dylibs)"
  while read -r f; do
    case "$(basename "$f")" in
      libgluon_*) strip -S "$f" 2>/dev/null || true ;;       # fat universal: debug info only
      *) strip -x "$f" 2>/dev/null || strip -S "$f" 2>/dev/null || true ;;
    esac
  done <"$macho_list"
  if command -v x86_64-w64-mingw32-strip >/dev/null && command -v i686-w64-mingw32-strip >/dev/null; then
    log "Stripping PE debug info (mingw strip --strip-debug) in lib/wine and lib/wined3d"
    find "$OUT/lib/wine" "$OUT/lib/wined3d" -type f ! -perm -u+x | while read -r f; do
      [ "$(head -c2 "$f" 2>/dev/null)" = MZ ] && echo "$f"
    done >"$ROOT/build/logs/stage-runtime-pe.txt"
    # arch from the path: i386-windows -> i686 strip, otherwise x86_64
    grep '/i386-windows/' "$ROOT/build/logs/stage-runtime-pe.txt" | xargs -n 50 -P 4 i686-w64-mingw32-strip --strip-debug 2>/dev/null || true
    grep -v '/i386-windows/' "$ROOT/build/logs/stage-runtime-pe.txt" | xargs -n 50 -P 4 x86_64-w64-mingw32-strip --strip-debug 2>/dev/null || true
  else
    echo "WARN: mingw strip not found; PE DLLs keep their debug info (install mingw-w64 on the build machine)"
  fi
fi
# Anything that was modified lost its signature: ad-hoc sign again (Gluon.app packaging re-signs the whole bundle).
while read -r f; do codesign -f -s - "$f" >/dev/null 2>&1 || echo "WARN: codesign failed for $f"; done <"$macho_list"

# 6. Audit ----------------------------------------------------------------------------------------------------------
log "Auditing the staged runtime"
fail=0
while read -r f; do
  absdeps="$(otool -L "$f" 2>/dev/null | sed -n 's/^[[:space:]]\([^ ]*\) (.*/\1/p' | grep -v -e '^/usr/lib/' -e '^/System/' -e '^@' || true)"
  [ -z "$absdeps" ] || { echo "ERROR: absolute dependency in $f: $absdeps"; fail=1; }
  id="$(otool -D "$f" 2>/dev/null | sed -n 2p)"
  case "$id" in /*) echo "ERROR: absolute install name in $f: $id"; fail=1 ;; esac
done <"$macho_list"
for f in "$OUT/gluon" "$OUT/scripts/steam-compat-map" "$OUT/scripts/install-steam.sh" "$OUT/scripts/import-gptk.sh" "$OUT/gluon.py"; do
  [ -f "$f" ] || continue
  if [ "$SWIFT" = 1 ] && [ "${f##*/}" != install-steam.sh ] && [ "${f##*/}" != import-gptk.sh ]; then
    if strings -a "$f" | grep -q -e '/Users/' -e '/opt/homebrew'; then echo "NOTE: $f embeds a host path (check)"; fi
    continue
  fi
  if grep -n -e '/Users/' -e '/opt/homebrew' -e 'dist/gluon/' "$f" | grep -v -e '^[0-9]*:#' >/dev/null; then
    echo "NOTE: $f mentions a repo path outside comments (check)"; grep -n -e '/Users/' -e '/opt/homebrew' "$f" | head -3
  fi
done
[ "$fail" = 0 ] || die "audit failed"
log "Runtime size: $(du -sh "$OUT" | cut -f1) (source $(du -sh "$SRC" | cut -f1); launcher: $([ "$SWIFT" = 1 ] && echo "native swift" || echo "python $(du -sh "$PYD" | cut -f1)"))"
log "Done: $OUT"
