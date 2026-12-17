#!/usr/bin/env bash
# Builds the libraries Wine loads at run time, for the variant's Unix side, into build/wine-libs-<arch> and stages them in <dist>/lib, where
# the launcher's DYLD_FALLBACK_LIBRARY_PATH finds them:
#   - GnuTLS (+ nettle with mini-gmp): Wine's schannel/bcrypt TLS, which games and DRM wrappers use for HTTPS.
#   - FreeType: Wine's font engine. Without it Wine has no fonts, so dialog units, text metrics and every Win32 dialog
#     are zero-sized.
# Each library is built minimal, without optional codecs. No host packages are installed. build.sh puts the prefix on
# PKG_CONFIG_PATH so Wine's configure finds the headers and the sonames it will dlopen.
#
# Usage: scripts/build-wine-libs.sh        (environment: VARIANT selects the runtime variant, default cx)
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
# shellcheck source=lib/build-prefix.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/build-prefix.sh"

readonly PFX="$WINE_LIBS_PREFIX"
readonly SRC_DIR="$ROOT/build/wine-libs-src"
readonly LIBS=(nettle gnutls freetype) # build order: gnutls needs nettle
# The versioned files staged in <dist>/lib (the prefix holds symlinks to them under shorter names), then the short
# names Wine's other libraries ask for.
readonly STAGED_LIBS=(libnettle.8.10.dylib libhogweed.6.10.dylib libgnutls.30.dylib libfreetype.6.dylib)
readonly STAGED_LINKS=("libnettle.8.dylib:libnettle.8.10.dylib" "libhogweed.6.dylib:libhogweed.6.10.dylib")

configure_build_environment() {
  # shellcheck disable=SC2119 # no extra linker flags
  export_toolchain
}

build_nettle() {
  ./configure --host="$(darwin_host_triple)" --prefix="$PFX" --enable-mini-gmp --disable-documentation \
    --disable-assembler --disable-static
  make -j"$JOBS"
  make install
}

build_gnutls() {
  PKG_CONFIG_PATH="$PFX/lib/pkgconfig" ./configure --host="$(darwin_host_triple)" --prefix="$PFX" \
    --with-nettle-mini --with-included-libtasn1 --with-included-unistring --without-p11-kit --without-zstd \
    --without-brotli --without-idn --without-tpm --without-tpm2 \
    --disable-guile --disable-doc --disable-tests --disable-tools --disable-cxx --disable-libdane --disable-nls \
    --disable-static --disable-openssl-compatibility --disable-dependency-tracking --disable-full-test-suite
  make -j"$JOBS"
  make install
}

# Wine only needs outlines and glyph bitmaps from TrueType, OpenType and bitmap fonts: no PNG, zlib, bzip2, brotli or
# HarfBuzz, so the library depends on libSystem alone.
build_freetype() {
  ./configure --host="$(darwin_host_triple)" --prefix="$PFX" --disable-static \
    --with-zlib=no --with-bzip2=no --with-png=no --with-brotli=no --with-harfbuzz=no
  make -j"$JOBS"
  make install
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

# is_staged <file name>: whether copy_libs puts a file or link of that name in <dist>/lib.
is_staged() {
  local name
  for name in "${STAGED_LIBS[@]}" "${STAGED_LINKS[@]%%:*}"; do
    [[ "$name" != "$1" ]] || return 0
  done
  return 1
}

# Makes the staged copies relocatable (dlopen("libgnutls.30.dylib") is resolved via DYLD_FALLBACK_LIBRARY_PATH). The
# libraries link each other by the absolute path of the prefix they were built in, which may be another worktree's;
# each of those dependencies must be staged, and becomes a sibling in <dist>/lib.
make_relocatable() {
  local lib f dep
  for lib in "${STAGED_LIBS[@]}"; do
    f="$OUT/lib/$lib"
    install_name_tool -id "@loader_path/$lib" "$f"
    while IFS= read -r dep; do
      is_staged "$(basename "$dep")" || die "$lib links $dep, which is not staged in $OUT/lib"
      install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$f"
    done < <(macho_deps "$f")
    codesign -f -s - "$f" >/dev/null 2>&1
  done
}

main() {
  build_prefix_if_stale "$(prefix_inputs_stamp "${BASH_SOURCE[0]}" "${LIBS[@]}")" "wine libraries"
  copy_libs
  make_relocatable
  echo "wine libraries staged in $OUT/lib"
}

main "$@"
