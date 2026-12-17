#!/bin/bash
# Stages a self-contained, relocatable runtime from a built dist/runtimes/<variant>: the tree that is signed, packed
# and published (scripts/sign-runtime.sh, scripts/runtime-artifact.sh) and that Gluon installs as
# runtimes/<variant> in its data folder.
#
# Usage: ./scripts/stage-runtime.sh [--variant=cx|arm64] [--src <dir>] [--out <dir>] [--no-strip] [--keep-dev-tools]
#                                   [--help]
#
# Needs only macOS base tools, plus the PE strip of the variant's MinGW toolchain (a build-time tool).
# See --help for what it does, step by step.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly LOGS="$LOGS_DIR"
readonly MACHO_LIST="$LOGS/stage-runtime-macho.txt"
readonly BUNDLE_LIST="$LOGS/stage-runtime-bundled.txt"
readonly PE_LIST="$LOGS/stage-runtime-pe.txt"
readonly BAD_MARKER="$LOGS/stage-runtime.bad"

SRC=""
OUT=""
DO_STRIP=1
KEEP_DEV=0

usage() {
  comment_block <<'EOF'
Stages a self-contained, relocatable runtime from a built dist/runtimes/<variant>: the tree that is signed, packed
and published (scripts/sign-runtime.sh, scripts/runtime-artifact.sh) and that Gluon installs as
runtimes/<variant> in its data folder.

Usage: ./scripts/stage-runtime.sh [--variant=cx|arm64] [--src <dir>] [--out <dir>] [--no-strip] [--keep-dev-tools]
                                  [--help]
  --variant          the variant (default cx)
  --src              built tree to stage (default dist/runtimes/<variant>; never modified)
  --out              output runtime directory (default build/runtime-stage/<variant>/runtime; removed first)
  --no-strip         keep debug info and local symbols (default: strip Mach-O and PE debug info)
  --keep-dev-tools   keep winegcc/widl/wrc/... in bin/ (default: only the programs a runtime runs)

What it does (all reproducible, nothing is installed on the host):
  1. copies the tree, leaving out the user's GPTK (never redistributed), headers, static and import libraries, man
     pages, Wine's developer tools and build stamps;
  2. makes every Mach-O outside an app bundle relocatable: no absolute install names or dependencies outside /usr/lib
     and /System (rewritten to @rpath / @loader_path); fails if anything is left;
  3. strips Mach-O (strip -S/-x) and PE debug info and signs the changed Mach-O files ad hoc. The arm64 wine.app is
     left as build.sh signed it: signing a file inside it would drop the bundle's entitlements;
  4. writes share/gluon/runtime-hash (scripts/runtime-hash.sh) and the license files, with the license of the toolchain
     whose runtime libraries are linked into the PE files (llvm-mingw for arm64).
Needs only macOS base tools, plus the PE strip of the variant's MinGW toolchain (a build-time tool).
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --help | -h) usage; exit 0 ;;
      --variant=*) use_variant "${1#--variant=}" ;;
      --src) SRC="$2"; shift ;;
      --out) OUT="$2"; shift ;;
      --no-strip) DO_STRIP=0 ;;
      --keep-dev-tools) KEEP_DEV=1 ;;
      *) unknown_argument "$1" ;;
    esac
    shift
  done
  SRC="$(absolute_path "${SRC:-$DIST}" "$PWD")"
  OUT="$(absolute_path "${OUT:-$ROOT/build/runtime-stage/$VARIANT/runtime}" "$PWD")"
}

check_paths() {
  [[ -x "$SRC/bin/wine" ]] || die "$SRC is not a built runtime (no bin/wine); run ./scripts/build.sh --variant=$VARIANT"
  [[ "$(cat "$SRC/share/gluon/variant" 2>/dev/null)" == "$VARIANT" ]] || die "$SRC is not a $VARIANT runtime"
  case "$OUT" in
    "$SRC" | "$SRC"/* | / | "$HOME") die "refusing to use $OUT as output directory" ;;
  esac
  mkdir -p "$LOGS"
}

# 1. Copy the tree.
copy_tree() {
  local excludes=(
    --exclude=__pycache__ --exclude=.DS_Store '--exclude=.gluon-*' --exclude=/include --exclude=/share/man
    --exclude=/lib/gptk --exclude=/lib/pkgconfig '--exclude=*.a' '--exclude=/lib/wine/*/*.a'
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
  [[ -z "$(proprietary_graphics_files "$OUT")" ]] || die "D3DMetal files found in the staged runtime"
  # The vkd3d-proton installer script is not needed at runtime.
  rm -f "$OUT/lib/vkd3d-proton/setup_vkd3d_proton.sh"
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

# Two lists: the Mach-O files the steps below change, and those inside an app bundle, which are only audited.
list_macho_files() {
  local f
  : >"$MACHO_LIST"
  : >"$BUNDLE_LIST"
  while IFS= read -r f; do
    is_macho "$f" || continue
    case "$f" in
      *.app/*) echo "$f" >>"$BUNDLE_LIST" ;;
      *) echo "$f" >>"$MACHO_LIST" ;;
    esac
  done < <(find "$OUT" -type f -perm -u+x -print | sort)
  log "$(wc -l <"$MACHO_LIST" | tr -d ' ') Mach-O files to normalise"
}

# Duplicate copies of a versioned dylib (libnettle.8.dylib next to libnettle.8.10.dylib) become symlinks, so a stale
# copy with build-dir paths cannot survive.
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

# 2. Rewrites the absolute install name and dependencies of every Mach-O file; anything that cannot be resolved to a
# sibling file is recorded and fails the run.
relocate_macho_files() {
  local f d id dep
  while read -r f; do
    d="$(dirname "$f")"
    id="$(otool -D "$f" 2>/dev/null | sed -n 2p || true)"
    case "$id" in
      /*)
        log "  id $(basename "$f"): $id -> @rpath/$(basename "$f")"
        install_name_tool -id "@rpath/$(basename "$f")" "$f"
        ;;
    esac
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

# The PE files of lib/wine and lib/wined3d. cx: the GNU MinGW strip of each architecture. arm64: llvm-mingw's
# llvm-strip, which handles ARM64EC, AArch64 and i386 alike.
strip_pe_files() {
  local f strip
  find "$OUT/lib/wine" "$OUT/lib/wined3d" -type f ! -perm -u+x | while read -r f; do
    if [[ "$(head -c2 "$f" 2>/dev/null)" == MZ ]]; then echo "$f"; fi
  done >"$PE_LIST"
  if [[ "$VARIANT" == arm64 ]]; then
    strip="$LLVM_MINGW/bin/llvm-strip"
    [[ -x "$strip" ]] || die "$strip not found; run ./scripts/build.sh --variant=arm64 or pass --no-strip"
    log "Stripping PE debug info (llvm-strip --strip-debug)"
    xargs -n 50 -P 4 "$strip" --strip-debug <"$PE_LIST" 2>/dev/null || true
    return 0
  fi
  if ! command -v x86_64-w64-mingw32-strip >/dev/null || ! command -v i686-w64-mingw32-strip >/dev/null; then
    die "the MinGW strip is not on PATH (mingw-w64 on the build machine); install it or pass --no-strip"
  fi
  log "Stripping PE debug info (mingw strip --strip-debug)"
  grep '/i386-windows/' "$PE_LIST" | xargs -n 50 -P 4 i686-w64-mingw32-strip --strip-debug 2>/dev/null || true
  grep -v '/i386-windows/' "$PE_LIST" | xargs -n 50 -P 4 x86_64-w64-mingw32-strip --strip-debug 2>/dev/null || true
}

# 3. Strip, then sign again what was changed: a changed Mach-O lost its signature (scripts/sign-runtime.sh replaces
# these ad hoc signatures with the Developer ID one).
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

# 4. Metadata.
write_metadata() {
  mkdir -p "$OUT/share/gluon" "$OUT/share/licenses"
  "$ROOT/scripts/runtime-hash.sh" --variant="$VARIANT" >"$OUT/share/gluon/runtime-hash"
  cp -f "$ROOT/LICENSE" "$OUT/share/licenses/gluon-LICENSE"
  cp -f "$ROOT/docs/LICENSES.md" "$OUT/share/licenses/LICENSES.md"
  # llvm-mingw's compiler-rt, libc++ and libunwind are linked statically into the arm64 PE files; its LICENSE.TXT has
  # the notices their licenses ask binary distributions to carry (docs/LICENSES.md).
  if [[ "$VARIANT" == arm64 ]]; then
    [[ -f "$LLVM_MINGW/LICENSE.TXT" ]] || die "$LLVM_MINGW/LICENSE.TXT not found; run ./scripts/build.sh --variant=arm64"
    cp -f "$LLVM_MINGW/LICENSE.TXT" "$OUT/share/licenses/llvm-mingw-LICENSE.TXT"
  fi
}

# Audit: no absolute dependency or install name may be left, and app bundles must still verify.
audit_runtime() {
  local f absdeps id app fail=0
  log "Auditing the staged runtime"
  while read -r f; do
    absdeps="$(otool_deps "$f" | grep -v -e '^/usr/lib/' -e '^/System/' -e '^@' || true)"
    [[ -z "$absdeps" ]] || { echo "ERROR: absolute dependency in $f: $absdeps"; fail=1; }
    id="$(otool -D "$f" 2>/dev/null | sed -n 2p)"
    case "$id" in /*) echo "ERROR: absolute install name in $f: $id"; fail=1 ;; esac
  done < <(cat "$MACHO_LIST" "$BUNDLE_LIST")
  while IFS= read -r app; do
    codesign --verify --strict "$app" || { echo "ERROR: $app does not verify"; fail=1; }
  done < <(find "$OUT" -type d -name '*.app' -prune)
  [[ "$fail" == 0 ]] || die "audit failed"
}

main() {
  parse_args "$@"
  check_paths
  copy_tree
  list_macho_files
  link_duplicate_dylibs
  relocate_macho_files
  strip_and_resign
  write_metadata
  audit_runtime
  log "Runtime size: $(du -sh "$OUT" | cut -f1) (source $(du -sh "$SRC" | cut -f1))"
  log "Done: $OUT"
}

main "$@"
