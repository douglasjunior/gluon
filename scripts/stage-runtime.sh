#!/bin/bash
# Stages a self-contained, relocatable Gluon runtime from a built dist/gluon, for Gluon.app/Contents/Resources/runtime/.
#
# Usage: ./scripts/stage-runtime.sh [--src <dist dir>] [--out <runtime dir>] [--no-strip] [--keep-dev-tools] [--help]
#
# Needs only macOS base tools (+ optional Homebrew mingw strip, a build-time tool, for PE debug stripping).
# See --help for what it does, step by step.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly DL="$ROOT/build/dl"
readonly LOGS="$LOGS_DIR"
readonly MACHO_LIST="$LOGS/stage-runtime-macho.txt"
readonly PE_LIST="$LOGS/stage-runtime-pe.txt"
readonly BAD_MARKER="$LOGS/stage-runtime.bad"

SRC="$ROOT/dist/gluon"
OUT="$ROOT/build/runtime-stage/runtime"
DO_STRIP=1
KEEP_DEV=0

usage() {
  comment_block <<'EOF'
Stages a self-contained, relocatable Gluon runtime from a built dist/gluon, for Gluon.app/Contents/Resources/runtime/.

Usage: ./scripts/stage-runtime.sh [--src <dist dir>] [--out <runtime dir>] [--no-strip] [--keep-dev-tools] [--help]
  --src   built tree to stage (default dist/gluon; never modified)
  --out   output runtime directory (default build/runtime-stage/runtime; removed first)
  --no-strip         keep debug info / local symbols (default: strip Mach-O and PE debug info)
  --keep-dev-tools   keep winegcc/widl/wrc/... in bin/ (default: only wine + wineserver)

What it does (all reproducible, nothing is installed on the host):
  1. copies the tree, leaving out the user's GPTK (never redistributed), headers, static/import libs, man pages,
     Wine's developer tools and __pycache__;
  2. makes every Mach-O relocatable: no absolute install names / dependencies outside /usr/lib and /System
     (rewritten to @rpath / @loader_path), duplicate dylib copies become symlinks; fails if anything is left;
  3. always builds the native Swift launcher from source (scripts/install-launcher.sh) and installs `gluon` and
     scripts/steam-compat-map, overwriting any launcher in the source tree (the launcher is not part of the prebuilt
     runtime), plus the Steam/GPTK helper scripts under scripts/ (they take the runtime location from their own path);
  4. strips Mach-O (strip -S/-x) and PE debug info (mingw strip --strip-debug, if available), ad-hoc re-signs;
  5. writes share/gluon/staged (marker: GPTK is then imported to ~/Library/Application Support/gluon/gptk) and the
     license files.
Needs only macOS base tools (+ optional Homebrew mingw strip, a build-time tool, for PE debug stripping).
EOF
  # The help has always ended with this line (the old `sed -n 2,22p` range included it); kept so the output is unchanged.
  echo "set -euo pipefail"
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --help | -h) usage; exit 0 ;;
      --src) SRC="$2"; shift ;;
      --out) OUT="$2"; shift ;;
      --no-strip) DO_STRIP=0 ;;
      --keep-dev-tools) KEEP_DEV=1 ;;
      *) unknown_argument "$1" ;;
    esac
    shift
  done
  SRC="$(absolute_path "$SRC" "$PWD")"
  OUT="$(absolute_path "$OUT" "$PWD")"
}

check_paths() {
  [[ -x "$SRC/bin/wine" ]] || die "$SRC is not a built Gluon tree (no bin/wine); run ./scripts/build.sh"
  [[ -f "$ROOT/components/launcher/Package.swift" ]] || die "components/launcher missing"
  case "$OUT" in
    "$SRC" | "$SRC"/* | / | "$HOME") die "refusing to use $OUT as output directory" ;;
  esac
  mkdir -p "$DL" "$LOGS"
}

# 1. Copy the tree, then add the launcher and the setup helper scripts.
copy_tree() {
  local excludes=(
    --exclude=__pycache__ --exclude=.DS_Store --exclude=/include --exclude=/share/man --exclude=/lib/gptk
    --exclude=/lib/pkgconfig '--exclude=*.a' '--exclude=/lib/wine/*/*.a'
  )
  local tool
  if [[ "$KEEP_DEV" == 0 ]]; then
    for tool in widl wrc wmc winebuild winegcc winecpp wineg++ winedump winemaker function_grep.pl; do
      excludes+=("--exclude=/bin/$tool")
    done
  fi
  log "Copying $SRC -> $OUT"
  rm -rf "$OUT"
  mkdir -p "$OUT"
  rsync -a "${excludes[@]}" "$SRC/" "$OUT/"
  # D3DMetal must never ship: fail loudly if anything of it slipped in.
  [[ -z "$(find "$OUT" \( -iname '*d3dmetal*' -o -iname 'libd3dshared*' \) -print | head -1)" ]] || die "D3DMetal files found in the staged runtime"
  # The vkd3d-proton installer script is not needed at runtime.
  rm -f "$OUT/lib/vkd3d-proton/setup_vkd3d_proton.sh"
  # The launcher is never taken from $SRC: always rebuilt from components/launcher (replaces a fetched runtime's copy).
  rm -f "$OUT/gluon" "$OUT/scripts/steam-compat-map" "$OUT/scripts/gluon-setup"
  "$ROOT/scripts/install-launcher.sh" "$OUT"
  mkdir -p "$OUT/scripts"
  local script
  for script in install-steam.sh import-gptk.sh gluon-setup.sh; do
    install -m 755 "$ROOT/scripts/$script" "$OUT/scripts/$script"
  done
}

# is_macho <file>: Mach-O thin/fat magic.
is_macho() {
  case "$(head -c4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" in
    cffaedfe | cefaedfe | feedfacf | feedface | cafebabe | bebafeca) return 0 ;;
    *) return 1 ;;
  esac
}

# otool_deps <file>: the dependencies (install names) a Mach-O file links against.
otool_deps() {
  otool -L "$1" 2>/dev/null | sed -n 's/^[[:space:]]\([^ ]*\) (.*/\1/p'
}

list_macho_files() {
  local f
  find "$OUT" -type f -perm -u+x -print | while read -r f; do
    if is_macho "$f"; then
      echo "$f"
    fi
  done | sort >"$MACHO_LIST"
  log "$(wc -l <"$MACHO_LIST" | tr -d ' ') Mach-O files to normalise"
}

# Duplicate copies of a versioned dylib (libnettle.8.dylib next to libnettle.8.10.dylib; build-gnutls.sh used to copy
# both) become symlinks, so a stale copy with build-dir paths cannot survive.
link_duplicate_dylibs() {
  local pair short full
  for pair in libnettle.8.dylib:libnettle.8.10.dylib libhogweed.6.dylib:libhogweed.6.10.dylib; do
    short="${pair%%:*}"
    full="${pair##*:}"
    if [[ -f "$OUT/lib/$short" && ! -L "$OUT/lib/$short" && -f "$OUT/lib/$full" ]]; then
      rm -f "$OUT/lib/$short"
      ln -s "$full" "$OUT/lib/$short"
    fi
  done
}

# Rewrites the absolute install name and dependencies of every Mach-O file; anything that cannot be resolved to a
# sibling file is recorded and fails the run.
relocate_macho_files() {
  local f d id dep
  while read -r f; do
    d="$(dirname "$f")"
    # install name: absolute -> @rpath/<basename>
    id="$(otool -D "$f" 2>/dev/null | sed -n 2p || true)"
    case "$id" in
      /*)
        log "  id $(basename "$f"): $id -> @rpath/$(basename "$f")"
        install_name_tool -id "@rpath/$(basename "$f")" "$f"
        ;;
    esac
    # dependencies: absolute and not system -> @loader_path/<basename> when that sibling exists
    otool_deps "$f" | sort -u | while read -r dep; do
      case "$dep" in /usr/lib/* | /System/* | @*) continue ;; esac
      if [[ -e "$d/$(basename "$dep")" ]]; then
        log "  dep $(basename "$f"): $dep -> @loader_path/$(basename "$dep")"
        install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$f"
      else
        echo "ERROR: $f depends on $dep" >&2
        echo x >>"$BAD_MARKER"
      fi
    done
  done <"$MACHO_LIST"
  if [[ -s "$BAD_MARKER" ]]; then
    rm -f "$BAD_MARKER"
    die "unresolvable absolute dependencies (see above)"
  fi
  rm -f "$BAD_MARKER"
}

# 3. Metadata.
write_metadata() {
  mkdir -p "$OUT/share/gluon" "$OUT/share/licenses"
  {
    echo "staged $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "source $(basename "$SRC")"
    echo "launcher swift"
  } >"$OUT/share/gluon/staged"
  cp -f "$ROOT/LICENSE" "$OUT/share/licenses/gluon-LICENSE" 2>/dev/null || true
  cp -f "$ROOT/docs/LICENSES.md" "$OUT/share/licenses/LICENSES.md" 2>/dev/null || true
}

strip_macho_files() {
  local f
  log "Stripping Mach-O (debug info; local symbols too, except in Gluon's own dylibs)"
  while read -r f; do
    case "$(basename "$f")" in
      libgluon_*) strip -S "$f" 2>/dev/null || true ;; # fat universal: debug info only
      *) strip -x "$f" 2>/dev/null || strip -S "$f" 2>/dev/null || true ;;
    esac
  done <"$MACHO_LIST"
}

strip_pe_files() {
  local f
  if ! command -v x86_64-w64-mingw32-strip >/dev/null || ! command -v i686-w64-mingw32-strip >/dev/null; then
    warn "mingw strip not found; PE DLLs keep their debug info (install mingw-w64 on the build machine)"
    return 0
  fi
  log "Stripping PE debug info (mingw strip --strip-debug) in lib/wine and lib/wined3d"
  find "$OUT/lib/wine" "$OUT/lib/wined3d" -type f ! -perm -u+x | while read -r f; do
    [[ "$(head -c2 "$f" 2>/dev/null)" == MZ ]] && echo "$f"
  done >"$PE_LIST"
  # arch from the path: i386-windows -> i686 strip, otherwise x86_64
  grep '/i386-windows/' "$PE_LIST" | xargs -n 50 -P 4 i686-w64-mingw32-strip --strip-debug 2>/dev/null || true
  grep -v '/i386-windows/' "$PE_LIST" | xargs -n 50 -P 4 x86_64-w64-mingw32-strip --strip-debug 2>/dev/null || true
}

# 4. Strip, then sign again. Anything that was modified lost its signature: ad-hoc sign again (Gluon.app packaging
# re-signs the whole bundle).
strip_and_resign() {
  local f
  if [[ "$DO_STRIP" == 1 ]]; then
    strip_macho_files
    strip_pe_files
  fi
  while read -r f; do
    codesign -f -s - "$f" >/dev/null 2>&1 || warn "codesign failed for $f"
  done <"$MACHO_LIST"
}

# 5. Audit: no absolute dependency or install name may be left, and the shipped scripts must not embed repo paths.
audit_runtime() {
  local f absdeps id fail=0
  log "Auditing the staged runtime"
  while read -r f; do
    absdeps="$(otool_deps "$f" | grep -v -e '^/usr/lib/' -e '^/System/' -e '^@' || true)"
    [[ -z "$absdeps" ]] || { echo "ERROR: absolute dependency in $f: $absdeps"; fail=1; }
    id="$(otool -D "$f" 2>/dev/null | sed -n 2p)"
    case "$id" in /*) echo "ERROR: absolute install name in $f: $id"; fail=1 ;; esac
  done <"$MACHO_LIST"
  for f in "$OUT/gluon" "$OUT/scripts/steam-compat-map" "$OUT/scripts/gluon-setup"; do
    if strings -a "$f" | grep -q -e '/Users/' -e '/opt/homebrew'; then echo "NOTE: $f embeds a host path (check)"; fi
  done
  for f in "$OUT/scripts/install-steam.sh" "$OUT/scripts/import-gptk.sh" "$OUT/scripts/gluon-setup.sh"; do
    if grep -n -e '/Users/' -e '/opt/homebrew' -e 'dist/gluon/' "$f" | grep -v -e '^[0-9]*:#' >/dev/null; then
      echo "NOTE: $f mentions a repo path outside comments (check)"
      grep -n -e '/Users/' -e '/opt/homebrew' "$f" | head -3
    fi
  done
  [[ "$fail" == 0 ]] || die "audit failed"
}

main() {
  parse_args "$@"
  check_paths
  copy_tree
  list_macho_files
  link_duplicate_dylibs
  relocate_macho_files
  write_metadata
  strip_and_resign
  audit_runtime
  log "Runtime size: $(du -sh "$OUT" | cut -f1) (source $(du -sh "$SRC" | cut -f1); launcher: native swift)"
  log "Done: $OUT"
}

main "$@"
