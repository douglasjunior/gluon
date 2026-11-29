#!/bin/bash
# Gluon build script. Builds Wine (x86_64, run under Rosetta 2), stages graphics backends,
# Steam integration and test samples into dist/gluon/.
#
# Usage: ./scripts/build.sh [--clean] [--help]
#   --clean  remove build/wine and dist/ before building
#
# This script never installs host packages. If a tool is missing it prints what is needed and exits.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
DIST="$ROOT/dist/gluon"
LOGS="$BUILD/logs"
WINE_SRC="$ROOT/third_party/wine"
JOBS="$(sysctl -n hw.ncpu)"

case "${1:-}" in
  --help|-h) sed -n '2,8p' "$0"; exit 0 ;;
  --clean) rm -rf "$BUILD/wine" "$ROOT/dist" ;;
esac

mkdir -p "$LOGS" "$DIST"
log() { echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

# Homebrew bison/flex are newer than the system ones.
export PATH="/opt/homebrew/opt/bison/bin:/opt/homebrew/opt/flex/bin:$PATH"

missing=""
for t in x86_64-w64-mingw32-gcc i686-w64-mingw32-gcc bison flex pkg-config make clang; do
  command -v "$t" >/dev/null || missing="$missing $t"
done
[ -z "$missing" ] || die "missing tools:$missing (ask the user to approve installing them; see docs/STATUS.md)"
arch -x86_64 /usr/bin/true 2>/dev/null || die "Rosetta 2 is not available"
[ -d "$WINE_SRC" ] || die "Wine source missing: git clone --branch wine-11.0 --depth 1 https://gitlab.winehq.org/wine/wine.git third_party/wine"

# 1. Wine ---------------------------------------------------------------------------------
if [ ! -x "$DIST/bin/wine" ]; then
  log "Applying patches from patches/wine/ (if any)"
  for p in "$ROOT"/patches/wine/*.patch; do
    [ -e "$p" ] || continue
    git -C "$WINE_SRC" apply --check "$p" 2>/dev/null && git -C "$WINE_SRC" apply "$p"
  done
  log "Building x86_64 GnuTLS for schannel (log: build/logs/gnutls.log)"
  "$ROOT/scripts/build-gnutls.sh" >/dev/null || die "gnutls build failed, see build/logs/gnutls.log"
  export PKG_CONFIG_PATH="$ROOT/build/deps-x86_64/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
  mkdir -p "$BUILD/wine"
  cd "$BUILD/wine"
  if [ ! -f Makefile ]; then
    log "Configuring Wine (log: build/logs/wine-configure.log)"
    "$WINE_SRC/configure" --prefix="$DIST" --enable-archs=i386,x86_64 --with-mingw \
      --host=x86_64-apple-darwin --without-x --without-freetype --without-dbus \
      --without-gstreamer --without-krb5 --without-netapi --without-pulse --without-sane \
      --without-udev --without-usb --without-v4l2 --without-wayland --disable-tests \
      CC="clang -arch x86_64" CXX="clang++ -arch x86_64" \
      >"$LOGS/wine-configure.log" 2>&1 || die "configure failed, see build/logs/wine-configure.log"
  fi
  log "Building Wine (log: build/logs/wine-build.log)"
  make -j"$JOBS" >"$LOGS/wine-build.log" 2>&1 || die "wine build failed, see build/logs/wine-build.log"
  make install >"$LOGS/wine-install.log" 2>&1 || die "wine install failed"
  cd "$ROOT"
fi

# 2. Graphics backends, Steam integration, samples ------------------------------------------
for s in stage-graphics.sh build-steam.sh build-samples.sh; do
  [ -x "$ROOT/scripts/$s" ] && "$ROOT/scripts/$s"
done

# 3. Launcher and manifests -------------------------------------------------------------------
install -m 755 "$ROOT/launcher/gluon" "$DIST/gluon"
install -m 644 "$ROOT/manifests/compatibilitytool.vdf" "$DIST/compatibilitytool.vdf"
install -m 644 "$ROOT/manifests/toolmanifest.vdf" "$DIST/toolmanifest.vdf"

log "Done: $DIST"
