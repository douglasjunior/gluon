#!/usr/bin/env bash
# Builds the x86_64 libraries Wine loads at run time into build/wine-libs-x86_64 and stages them in <dist>/lib, where
# the launcher's DYLD_FALLBACK_LIBRARY_PATH finds them:
#   - GnuTLS (+ nettle with mini-gmp): Wine's schannel/bcrypt TLS, which games and DRM wrappers use for HTTPS.
#   - FreeType: Wine's font engine. Without it Wine has no fonts, so dialog units, text metrics and every Win32 dialog
#     are zero-sized.
# Each library is built minimal, without optional codecs. No host packages are installed. build.sh puts the prefix on
# PKG_CONFIG_PATH so Wine's configure finds the headers and the sonames it will dlopen.
#
# Usage: scripts/build-wine-libs.sh        (environment: DIST selects the runtime tree, default dist/gluon)
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly PFX="$WINE_LIBS_PREFIX"
readonly DL="$ROOT/build/dl"
readonly LOGS="$LOGS_DIR"
readonly OUT="${DIST:-$ROOT/dist/gluon}"
readonly DEPS="$ROOT/scripts/deps.sh" # URLs and sha256 pins live in sbom.cdx.json
readonly LIBS=(nettle gnutls freetype) # build order: gnutls needs nettle
# The versioned files staged in <dist>/lib (the prefix holds symlinks to them under shorter names), then the short
# names Wine's other libraries ask for.
readonly STAGED_LIBS=(libnettle.8.10.dylib libhogweed.6.10.dylib libgnutls.30.dylib libfreetype.6.dylib)
readonly STAGED_LINKS=("libnettle.8.dylib:libnettle.8.10.dylib" "libhogweed.6.dylib:libhogweed.6.10.dylib")
JOBS="$(cpu_count)"
readonly JOBS

# Sources are unpacked here and removed after the build.
readonly SRC_DIR="$ROOT/build/wine-libs-src"

build_nettle() (
  ./configure --host=x86_64-apple-darwin --prefix="$PFX" --enable-mini-gmp --disable-documentation \
    --disable-assembler --disable-static \
    && make -j"$JOBS" && make install
)

build_gnutls() (
  PKG_CONFIG_PATH="$PFX/lib/pkgconfig" ./configure --host=x86_64-apple-darwin --prefix="$PFX" \
    --with-nettle-mini --with-included-libtasn1 --with-included-unistring --without-p11-kit --without-zstd \
    --without-brotli --without-idn --without-tpm --without-tpm2 \
    --disable-guile --disable-doc --disable-tests --disable-tools --disable-cxx --disable-libdane --disable-nls \
    --disable-static --disable-openssl-compatibility --disable-dependency-tracking --disable-full-test-suite \
    && make -j"$JOBS" && make install
)

# Wine only needs outlines and glyph bitmaps from TrueType, OpenType and bitmap fonts: no PNG, zlib, bzip2, brotli or
# HarfBuzz, so the library depends on libSystem alone.
build_freetype() (
  ./configure --host=x86_64-apple-darwin --prefix="$PFX" --disable-static \
    --with-zlib=no --with-bzip2=no --with-png=no --with-brotli=no --with-harfbuzz=no \
    && make -j"$JOBS" && make install
)

# build_library <name>: unpacks the pinned archive and runs the library's build_<name> in its source directory.
build_library() {
  local name="$1" version archive
  version="$("$DEPS" get "$name" version)"
  archive="$("$DEPS" fetch "$name" "$DL/$("$DEPS" get "$name" file)")"
  tar -C "$SRC_DIR" -xf "$archive"
  log "$name (log: build/logs/$name.log)"
  (cd "$SRC_DIR/$name-$version" && "build_$name") >"$LOGS/$name.log" 2>&1
}

build_all() {
  local name
  rm -rf "$SRC_DIR"
  mkdir -p "$SRC_DIR"
  local min
  min="$(min_macos)"
  export CC="clang -arch x86_64" CXX="clang++ -arch x86_64" MACOSX_DEPLOYMENT_TARGET="$min"
  export CFLAGS="-O2 -mmacosx-version-min=$min" LDFLAGS="-mmacosx-version-min=$min"
  for name in "${LIBS[@]}"; do
    build_library "$name"
  done
  rm -rf "$SRC_DIR"
}

# Copies only the real (versioned) files; the short names are symlinks. (A plain `cp` of the prefix's symlinks would
# leave regular duplicates whose install names / dependencies still point into the prefix.)
copy_libs() {
  local lib link
  for lib in "${STAGED_LIBS[@]}"; do
    cp -f "$PFX/lib/$lib" "$OUT/lib/"
  done
  for link in "${STAGED_LINKS[@]}"; do
    ln -sfn "${link#*:}" "$OUT/lib/${link%%:*}"
  done
}

# Makes the staged copies relocatable (dlopen("libgnutls.30.dylib") is resolved via DYLD_FALLBACK_LIBRARY_PATH).
make_relocatable() {
  local lib f dep
  for lib in "${STAGED_LIBS[@]}"; do
    f="$OUT/lib/$lib"
    install_name_tool -id "@loader_path/$lib" "$f"
    for dep in $(otool -L "$f" | awk -v prefix="$PFX" 'index($1, prefix) == 1 {print $1}'); do
      install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$f"
    done
    codesign -f -s - "$f" >/dev/null 2>&1
  done
}

# The pinned archives, the build flags (this script) and the deployment target decide what the prefix holds.
inputs_stamp() {
  printf '%s+%s+macos%s\n' "$("$DEPS" hash "${LIBS[@]}")" "$(sha256_file "${BASH_SOURCE[0]}")" "$(min_macos)"
}

main() {
  mkdir -p "$DL" "$LOGS" "$OUT/lib"
  local stamp
  stamp="$(inputs_stamp)"
  if [[ "$(cat "$PFX/.gluon-stamp" 2>/dev/null || true)" == "$stamp" ]]; then
    echo "wine libraries already built"
  else
    rm -rf "$PFX" && mkdir -p "$PFX"
    build_all
    printf '%s\n' "$stamp" >"$PFX/.gluon-stamp"
  fi
  copy_libs
  make_relocatable
  echo "wine libraries staged in $OUT/lib"
}

main "$@"
