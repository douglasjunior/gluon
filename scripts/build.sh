#!/bin/bash
# Gluon build script. Builds Wine from CodeWeavers' public LGPL source (x86_64, run under Rosetta 2), stages graphics backends,
# Steam integration and test samples into dist/gluon/.
#
# Usage: ./scripts/build.sh [--wine=cx|upstream] [--clean] [--help]
#   --wine=cx        (default) CodeWeavers LGPL Wine 26.3.0 -> dist/gluon ("Gluon")
#   --wine=upstream  upstream WineHQ wine-11.0 (+ patches/wine-upstream) -> dist/gluon-wine11 ("Gluon (Wine 11)")
#   --clean          remove the selected variant's build dir and dist before building
#
# This script never installs host packages. If a tool is missing it prints what is needed and exits.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
LOGS="$BUILD/logs"
JOBS="$(sysctl -n hw.ncpu)"

VARIANT=cx CLEAN=0
for arg in "$@"; do
  case "$arg" in
    --help|-h) sed -n '2,10p' "$0"; exit 0 ;;
    --wine=cx) VARIANT=cx ;;
    --wine=upstream) VARIANT=upstream ;;
    --clean) CLEAN=1 ;;
    *) echo "unknown argument: $arg (see --help)" >&2; exit 2 ;;
  esac
done

if [ "$VARIANT" = cx ]; then
  DIST="$ROOT/dist/gluon"
  WINE_SRC="$ROOT/third_party/wine-cx"
  WINE_BUILD="$BUILD/wine-cx"
  PATCH_DIR="$ROOT/patches/wine-cx"
  WINE_TARBALL_URL=https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz
  WINE_TARBALL_SHA=ac99c8ca4b3848f3e81784135f023df266b61c2345726ea55a50b3e030dd6872
  WINE_TARBALL="$BUILD/dl/wine-cx-26.3.0.tar.gz"
  TOOL_VDF="$ROOT/manifests/compatibilitytool.vdf"
else
  DIST="$ROOT/dist/gluon-wine11"
  WINE_SRC="$ROOT/third_party/wine"
  WINE_BUILD="$BUILD/wine-upstream"
  PATCH_DIR="$ROOT/patches/wine-upstream"
  WINE_TARBALL_URL=https://dl.winehq.org/wine/source/11.0/wine-11.0.tar.xz
  WINE_TARBALL_SHA=c07a6857933c1fc60dff5448d79f39c92481c1e9db5aa628db9d0358446e0701
  WINE_TARBALL="$BUILD/dl/wine-11.0.tar.xz"
  TOOL_VDF="$ROOT/manifests/compatibilitytool-wine11.vdf"
fi
# Consumed by build-gnutls.sh, stage-graphics.sh, build-steam.sh
export DIST WINE_SRC WINE_BUILD VARIANT
[ "$CLEAN" = 0 ] || rm -rf "$WINE_BUILD" "$DIST"

mkdir -p "$LOGS" "$DIST" "$BUILD/dl"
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
command -v patch >/dev/null || die "missing tool: patch"

# 1. Wine ---------------------------------------------------------------------------------
if [ ! -x "$DIST/bin/wine" ]; then
  stamp="$(cat "$PATCH_DIR"/*.patch | shasum -a 256 | cut -d' ' -f1)"
  if [ "$VARIANT" = cx ]; then
    # Fetch + verify the pinned CodeWeavers LGPL source (only the sources/wine tree is used; no CrossOver
    # product binaries are ever downloaded), extract it and apply patches/wine-cx/*.patch.
    stamp="$WINE_TARBALL_SHA+$stamp"
    if [ "$(cat "$WINE_SRC/.gluon-stamp" 2>/dev/null)" != "$stamp" ]; then
      if [ ! -f "$WINE_TARBALL" ]; then
        log "Downloading CodeWeavers Wine source 26.3.0"
        curl -fL -o "$WINE_TARBALL.part" "$WINE_TARBALL_URL" && mv "$WINE_TARBALL.part" "$WINE_TARBALL"
      fi
      [ "$(shasum -a 256 "$WINE_TARBALL" | cut -d' ' -f1)" = "$WINE_TARBALL_SHA" ] || die "checksum mismatch for $WINE_TARBALL"
      log "Extracting Wine source and applying patches/wine-cx/"
      rm -rf "$WINE_SRC" "$WINE_BUILD"
      mkdir -p "$WINE_SRC"
      tar -xzf "$WINE_TARBALL" -C "$WINE_SRC" --strip-components=2 sources/wine
      for p in "$PATCH_DIR"/*.patch; do
        patch -p1 -d "$WINE_SRC" -s <"$p" || die "patch failed: $p"
      done
      "$ROOT/scripts/prepare-lsteamclient.sh" >"$LOGS/lsteamclient-prepare.log" 2>&1 || die "lsteamclient prepare failed, see build/logs/lsteamclient-prepare.log"
      echo "$stamp" >"$WINE_SRC/.gluon-stamp"
    fi
  else
    # Upstream WineHQ release tarball wine-11.0 (the tag db11d0fe in deps.lock), sha256-verified, plus patches/wine-upstream/*.patch.
    stamp="$WINE_TARBALL_SHA+$stamp"
    if [ "$(cat "$WINE_SRC/.gluon-stamp" 2>/dev/null)" != "$stamp" ]; then
      if [ ! -f "$WINE_TARBALL" ]; then
        log "Downloading upstream Wine 11.0 source"
        curl -fL -o "$WINE_TARBALL.part" "$WINE_TARBALL_URL" && mv "$WINE_TARBALL.part" "$WINE_TARBALL"
      fi
      [ "$(shasum -a 256 "$WINE_TARBALL" | cut -d' ' -f1)" = "$WINE_TARBALL_SHA" ] || die "checksum mismatch for $WINE_TARBALL"
      log "Extracting Wine source and applying patches/wine-upstream/"
      rm -rf "$WINE_SRC" "$WINE_BUILD"
      mkdir -p "$WINE_SRC"
      tar -xJf "$WINE_TARBALL" -C "$WINE_SRC" --strip-components=1
      for p in "$PATCH_DIR"/*.patch; do
        patch -p1 -d "$WINE_SRC" -s <"$p" || die "patch failed: $p"
      done
      "$ROOT/scripts/prepare-lsteamclient.sh" >"$LOGS/lsteamclient-prepare.log" 2>&1 || die "lsteamclient prepare failed, see build/logs/lsteamclient-prepare.log"
      echo "$stamp" >"$WINE_SRC/.gluon-stamp"
    fi
  fi
  log "Building x86_64 GnuTLS for schannel (log: build/logs/gnutls.log)"
  "$ROOT/scripts/build-gnutls.sh" >/dev/null || die "gnutls build failed, see build/logs/gnutls.log"
  export PKG_CONFIG_PATH="$ROOT/build/deps-x86_64/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
  mkdir -p "$WINE_BUILD"
  cd "$WINE_BUILD"
  if [ ! -f Makefile ]; then
    log "Configuring Wine (log: build/logs/wine-$VARIANT-configure.log)"
    "$WINE_SRC/configure" --prefix="$DIST" --enable-archs=i386,x86_64 --with-mingw \
      --host=x86_64-apple-darwin --without-x --without-freetype --without-dbus \
      --without-gstreamer --without-krb5 --without-netapi --without-pulse --without-sane \
      --without-udev --without-usb --without-v4l2 --without-wayland --disable-tests \
      CC="clang -arch x86_64" CXX="clang++ -arch x86_64" \
      >"$LOGS/wine-$VARIANT-configure.log" 2>&1 || die "configure failed, see build/logs/wine-$VARIANT-configure.log"
  fi
  log "Building Wine (log: build/logs/wine-$VARIANT-build.log)"
  make -j"$JOBS" >"$LOGS/wine-$VARIANT-build.log" 2>&1 || die "wine build failed, see build/logs/wine-$VARIANT-build.log"
  make install >"$LOGS/wine-$VARIANT-install.log" 2>&1 || die "wine install failed"
  cd "$ROOT"
fi

# 2. Graphics backends, Steam integration, samples ------------------------------------------
for s in stage-graphics.sh build-steam.sh build-samples.sh; do
  [ -x "$ROOT/scripts/$s" ] && "$ROOT/scripts/$s"
done

# 3. Launcher and manifests -------------------------------------------------------------------
install -m 755 "$ROOT/launcher/gluon" "$DIST/gluon"
install -m 644 "$TOOL_VDF" "$DIST/compatibilitytool.vdf"
install -m 644 "$ROOT/manifests/toolmanifest.vdf" "$DIST/toolmanifest.vdf"

mkdir -p "$DIST/share/gluon"
echo "$VARIANT" >"$DIST/share/gluon/variant"

log "Done: $DIST (wine variant: $VARIANT)"
