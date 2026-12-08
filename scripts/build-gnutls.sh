#!/usr/bin/env bash
# Builds a minimal x86_64 GnuTLS (+ nettle with mini-gmp) into build/deps-x86_64 so that Wine's schannel/bcrypt TLS
# works (games and DRM wrappers use HTTPS). No host packages are installed. The dylibs are copied to dist/gluon/lib/
# where the launcher's DYLD_FALLBACK_LIBRARY_PATH finds them.
#
# Usage: scripts/build-gnutls.sh        (environment: DIST selects the runtime tree, default dist/gluon)
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly PFX="$ROOT/build/deps-x86_64"
readonly DL="$ROOT/build/dl"
readonly LOGS="$LOGS_DIR"
readonly OUT="${DIST:-$ROOT/dist/gluon}"
readonly NETTLE=nettle-3.10.1
readonly GNUTLS=gnutls-3.8.9
readonly DEPS="$ROOT/scripts/deps.sh" # URLs and sha256 pins live in sbom.cdx.json
JOBS="$(cpu_count)"
readonly JOBS

# Sources are unpacked here and removed after the build.
readonly SRC_DIR="$ROOT/build/deps-src"

build_nettle() (
  cd "$SRC_DIR/$NETTLE"
  ./configure --host=x86_64-apple-darwin --prefix="$PFX" --enable-mini-gmp --disable-documentation \
    --disable-assembler --disable-static \
    && make -j"$JOBS" && make install
)

build_gnutls_lib() (
  cd "$SRC_DIR/$GNUTLS"
  PKG_CONFIG_PATH="$PFX/lib/pkgconfig" ./configure --host=x86_64-apple-darwin --prefix="$PFX" \
    --with-nettle-mini --with-included-libtasn1 --with-included-unistring --without-p11-kit --without-zstd --without-brotli --without-idn --without-tpm --without-tpm2 \
    --disable-guile --disable-doc --disable-tests --disable-tools --disable-cxx --disable-libdane --disable-nls \
    --disable-static --disable-openssl-compatibility --disable-dependency-tracking --disable-full-test-suite \
    && make -j"$JOBS" && make install
)

build_x86_64_gnutls() {
  "$DEPS" fetch nettle "$DL/$NETTLE.tar.gz" >/dev/null
  "$DEPS" fetch gnutls "$DL/$GNUTLS.tar.xz" >/dev/null
  local min
  min="$(min_macos)"
  export CC="clang -arch x86_64" CXX="clang++ -arch x86_64" MACOSX_DEPLOYMENT_TARGET="$min"
  export CFLAGS="-O2 -mmacosx-version-min=$min" LDFLAGS="-mmacosx-version-min=$min"
  rm -rf "$SRC_DIR"
  mkdir -p "$SRC_DIR"
  tar -C "$SRC_DIR" -xf "$DL/$NETTLE.tar.gz"
  tar -C "$SRC_DIR" -xf "$DL/$GNUTLS.tar.xz"
  log "nettle (log: build/logs/nettle.log)"
  build_nettle >"$LOGS/nettle.log" 2>&1
  log "gnutls (log: build/logs/gnutls.log)"
  build_gnutls_lib >"$LOGS/gnutls.log" 2>&1
  rm -rf "$SRC_DIR"
}

# Copies only the real (versioned) files; the short names are symlinks. (A plain `cp` of the prefix's symlinks would
# leave regular duplicates whose install names / dependencies still point into build/deps-x86_64.)
copy_libs() {
  cp -f "$PFX"/lib/libgnutls.30.dylib "$PFX"/lib/libnettle.8.10.dylib "$PFX"/lib/libhogweed.6.10.dylib "$OUT/lib/"
  ln -sfn libnettle.8.10.dylib "$OUT/lib/libnettle.8.dylib"
  ln -sfn libhogweed.6.10.dylib "$OUT/lib/libhogweed.6.dylib"
}

# Makes the staged copies relocatable (dlopen("libgnutls.30.dylib") is resolved via DYLD_FALLBACK_LIBRARY_PATH).
make_relocatable() {
  local f dep
  for f in "$OUT"/lib/libgnutls.30.dylib "$OUT"/lib/libhogweed.6.10.dylib "$OUT"/lib/libnettle.8.10.dylib; do
    [[ -f "$f" ]] || continue
    install_name_tool -id "@loader_path/$(basename "$f")" "$f" 2>/dev/null || true
    for dep in $(otool -L "$f" | awk '/deps-x86_64/ {print $1}'); do
      install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$f"
    done
    codesign -f -s - "$f" >/dev/null 2>&1 || true
  done
}

main() {
  mkdir -p "$DL" "$LOGS" "$PFX" "$OUT/lib"
  local stamp
  stamp="$NETTLE+$GNUTLS+macos$(min_macos)"
  if [[ -f "$PFX/lib/libgnutls.30.dylib" && "$(cat "$PFX/.gluon-stamp" 2>/dev/null || true)" == "$stamp" ]]; then
    echo "gnutls already built"
  else
    rm -rf "$PFX" && mkdir -p "$PFX"
    build_x86_64_gnutls
    printf '%s\n' "$stamp" >"$PFX/.gluon-stamp"
  fi
  copy_libs
  make_relocatable
  echo "gnutls staged in $OUT/lib"
}

main "$@"
