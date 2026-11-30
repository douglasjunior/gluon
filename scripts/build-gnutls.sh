#!/usr/bin/env bash
# Builds a minimal x86_64 GnuTLS (+ nettle with mini-gmp) into build/deps-x86_64 so that Wine's
# schannel/bcrypt TLS works (games and DRM wrappers use HTTPS). No host packages are installed.
# The dylibs are copied to dist/gluon/lib/ where the launcher's DYLD_FALLBACK_LIBRARY_PATH finds them.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PFX="$ROOT/build/deps-x86_64"
DL="$ROOT/build/dl"
LOGS="$ROOT/build/logs"
OUT="${DIST:-$ROOT/dist/gluon}"
JOBS="$(sysctl -n hw.ncpu)"
NETTLE=nettle-3.10.1
GNUTLS=gnutls-3.8.9
DEPS="$ROOT/scripts/deps.sh"  # URLs and sha256 pins live in sbom.cdx.json
mkdir -p "$DL" "$LOGS" "$PFX" "$OUT/lib"
if [ -f "$PFX/lib/libgnutls.30.dylib" ]; then echo "gnutls already built"; else
  "$DEPS" fetch nettle "$DL/$NETTLE.tar.gz" >/dev/null; "$DEPS" fetch gnutls "$DL/$GNUTLS.tar.xz" >/dev/null
  export CC="clang -arch x86_64" CXX="clang++ -arch x86_64" MACOSX_DEPLOYMENT_TARGET=15.0
  export CFLAGS="-O2 -mmacosx-version-min=15.0" LDFLAGS="-mmacosx-version-min=15.0"
  B="$ROOT/build/deps-src"; rm -rf "$B"; mkdir -p "$B"; tar -C "$B" -xf "$DL/$NETTLE.tar.gz"; tar -C "$B" -xf "$DL/$GNUTLS.tar.xz"
  echo "==> nettle (log: build/logs/nettle.log)"
  ( cd "$B/$NETTLE" && ./configure --host=x86_64-apple-darwin --prefix="$PFX" --enable-mini-gmp --disable-documentation \
      --disable-assembler --disable-static && make -j"$JOBS" && make install ) >"$LOGS/nettle.log" 2>&1
  echo "==> gnutls (log: build/logs/gnutls.log)"
  ( cd "$B/$GNUTLS" && PKG_CONFIG_PATH="$PFX/lib/pkgconfig" ./configure --host=x86_64-apple-darwin --prefix="$PFX" \
      --with-nettle-mini --with-included-libtasn1 --with-included-unistring --without-p11-kit --without-zstd --without-brotli --without-idn --without-tpm --without-tpm2 \
      --disable-guile --disable-doc --disable-tests --disable-tools --disable-cxx --disable-libdane --disable-nls \
      --disable-static --disable-openssl-compatibility --disable-dependency-tracking --disable-full-test-suite \
      && make -j"$JOBS" && make install ) >"$LOGS/gnutls.log" 2>&1
  rm -rf "$B"
fi
# Copy only the real (versioned) files; the short names are symlinks. (A plain `cp` of the prefix's symlinks used to
# leave regular duplicates whose install names / dependencies still pointed into build/deps-x86_64.)
cp -f "$PFX"/lib/libgnutls.30.dylib "$PFX"/lib/libnettle.8.10.dylib "$PFX"/lib/libhogweed.6.10.dylib "$OUT/lib/"
ln -sfn libnettle.8.10.dylib "$OUT/lib/libnettle.8.dylib"
ln -sfn libhogweed.6.10.dylib "$OUT/lib/libhogweed.6.dylib"
# make the staged copies relocatable (dlopen("libgnutls.30.dylib") is resolved via DYLD_FALLBACK_LIBRARY_PATH)
for f in "$OUT"/lib/libgnutls.30.dylib "$OUT"/lib/libhogweed.6.10.dylib "$OUT"/lib/libnettle.8.10.dylib; do
  [ -f "$f" ] || continue
  install_name_tool -id "@loader_path/$(basename "$f")" "$f" 2>/dev/null || true
  for dep in $(otool -L "$f" | awk '/deps-x86_64/ {print $1}'); do
    install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$f"
  done
  codesign -f -s - "$f" >/dev/null 2>&1 || true
done
echo "gnutls staged in $OUT/lib"
