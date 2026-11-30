#!/bin/bash
# Builds the Gluon enabler dylib, lsteamclient (PE + Unix) and gluon_bridge.exe into dist/gluon/ (or $DIST).
# DIST, WINE_SRC and WINE_BUILD may be set by build.sh to target another Wine variant.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="${DIST:-$ROOT/dist/gluon}"
OUT="$DIST/lib"
WINE_SRC="${WINE_SRC:-$ROOT/third_party/wine-cx}"
WINE_BUILD="${WINE_BUILD:-$ROOT/build/wine-cx}"
NP="$ROOT/third_party/NotProton"
JOBS="$(sysctl -n hw.ncpu)"
export PATH="/opt/homebrew/opt/bison/bin:/opt/homebrew/opt/flex/bin:$PATH"
mkdir -p "$OUT"

# 1. Enabler dylib (universal arm64 + x86_64)
echo "==> enabler"
# Dobby is its own submodule (third_party/dobby); NotProton's Makefile expects it at vendor/dobby, so link it there
# (the NotProton submodule is configured with ignore = untracked, so the link never dirties it).
[ -f "$ROOT/third_party/dobby/CMakeLists.txt" ] || { echo "ERROR: third_party/dobby missing (run: git submodule update --init)" >&2; exit 1; }
[ -f "$NP/Makefile" ] || { echo "ERROR: third_party/NotProton missing (run: git submodule update --init)" >&2; exit 1; }
if [ ! -L "$NP/vendor/dobby" ]; then
  [ ! -e "$NP/vendor/dobby" ] || rmdir "$NP/vendor/dobby" 2>/dev/null || { echo "ERROR: $NP/vendor/dobby exists and is not a link; remove it" >&2; exit 1; }
  ln -s ../../dobby "$NP/vendor/dobby"
fi
[ -f "$NP/build/dobby/libdobby.a" ] || make -C "$NP" dobby >/dev/null
make -C "$NP" dylib >/dev/null
cp -f "$NP/out/notproton.dylib" "$OUT/libgluon_enabler.dylib"
install_name_tool -id @rpath/libgluon_enabler.dylib "$OUT/libgluon_enabler.dylib"
codesign -f -s - "$OUT/libgluon_enabler.dylib" >/dev/null 2>&1
mkdir -p "$DIST/share/signatures/macos.arm64"
cp -f "$NP/signatures/macos.arm64/"*.json "$DIST/share/signatures/macos.arm64/"

# 1b. Overlay shim (NotProton overlay-shim, universal): lets Valve's overlay hooks see D3DMetal 4 / HDR frames.
# lsteamclient dlopens it via NOTPROTON_OVERLAY_SHIM (set by the launcher) and calls np_overlay_shim_install.
echo "==> overlay shim"
SHIM_TMP="$ROOT/build/overlay-shim"
mkdir -p "$SHIM_TMP"
SHIM_FLAGS="-mmacosx-version-min=15.0 -Werror=unguarded-availability-new -dynamiclib -O2 -Wall -Wextra \
  -install_name @rpath/libgluon_overlay_shim.dylib -framework Metal -framework QuartzCore \
  -framework CoreGraphics -framework CoreFoundation -framework Foundation"
for a in arm64 x86_64; do
  # shellcheck disable=SC2086
  clang -arch $a $SHIM_FLAGS -o "$SHIM_TMP/shim.$a.dylib" "$NP/overlay-shim/overlay_shim.m"
done
lipo -create "$SHIM_TMP/shim.arm64.dylib" "$SHIM_TMP/shim.x86_64.dylib" -output "$OUT/libgluon_overlay_shim.dylib"
codesign -f -s - "$OUT/libgluon_overlay_shim.dylib" >/dev/null 2>&1

# 1c. Overlay GL fix: Valve's overlay streams its vertex data with thousands of tiny glBufferSubData calls per
# frame; on Apple's Metal-backed OpenGL each forces a command-buffer submit (fps decay on GL/wined3d titles).
# The launcher appends this library to STEAM_DYLD_INSERT_LIBRARIES; it rebinds the overlay's dlsym import.
echo "==> overlay glfix"
GLFIX_TMP="$ROOT/build/overlay-glfix"
mkdir -p "$GLFIX_TMP"
for a in arm64 x86_64; do
  clang -arch $a -mmacosx-version-min=15.0 -dynamiclib -O2 -Wall -Wextra -install_name @rpath/libgluon_overlay_glfix.dylib \
    -o "$GLFIX_TMP/glfix.$a.dylib" "$ROOT/components/overlay-glfix/overlay_glfix.c"
done
lipo -create "$GLFIX_TMP/glfix.arm64.dylib" "$GLFIX_TMP/glfix.x86_64.dylib" -output "$OUT/libgluon_overlay_glfix.dylib"
codesign -f -s - "$OUT/libgluon_overlay_glfix.dylib" >/dev/null 2>&1

[ -d "$WINE_BUILD" ] || { echo "WARN: $WINE_BUILD missing, skipping lsteamclient/gluon_bridge"; exit 0; }

# 2. lsteamclient (tree copied into the Wine source by scripts/prepare-lsteamclient.sh before configure)
LSC_TREE="$NP/build/lsteamclient"

if true; then  # always refresh: `make install` may have put its own copy there
  echo "==> lsteamclient (PE)"
  make -C "$WINE_BUILD" -j"$JOBS" \
    dlls/lsteamclient/i386-windows/lsteamclient.dll \
    dlls/lsteamclient/x86_64-windows/lsteamclient.dll >/dev/null
  cp -f "$WINE_BUILD/dlls/lsteamclient/i386-windows/lsteamclient.dll" "$OUT/wine/i386-windows/lsteamclient.dll"
  cp -f "$WINE_BUILD/dlls/lsteamclient/x86_64-windows/lsteamclient.dll" "$OUT/wine/x86_64-windows/lsteamclient.dll"
fi
# Games' steam_api loads "steamclient64.dll"/"steamclient.dll"; serve them as builtin aliases of lsteamclient.
cp -f "$OUT/wine/x86_64-windows/lsteamclient.dll" "$OUT/wine/x86_64-windows/steamclient64.dll"
cp -f "$OUT/wine/i386-windows/lsteamclient.dll" "$OUT/wine/i386-windows/steamclient.dll"

# `make install` leaves a ~4 KB stub lsteamclient.so; only a real build is large.
if [ "$(stat -f%z "$OUT/wine/x86_64-unix/lsteamclient.so" 2>/dev/null || echo 0)" -lt 100000 ]; then
  echo "==> lsteamclient (unix x86_64)"
  LSC_OBJ="$ROOT/build/lsteamclient-unix-$(basename "$WINE_BUILD")"
  mkdir -p "$LSC_OBJ"
  cpps=$(sed -n 's/^[[:space:]]*\([A-Za-z0-9_]*\.cpp\)[[:space:]]*\\*$/\1/p' "$LSC_TREE/Makefile.in")
  export CXXFLAGS="-arch x86_64 -mmacosx-version-min=15.0 -I$WINE_BUILD/dlls/lsteamclient -I$WINE_SRC/dlls/lsteamclient -I$WINE_BUILD/include -I$WINE_SRC/include -D__WINESRC__ -DSTEAM_API_EXPORTS -Dprivate=public -Dprotected=public -DWINE_UNIX_LIB -DWINE_NO_INLINE_STRING -Wno-pragma-pack -fPIC -fasynchronous-unwind-tables -O2"
  export LSC_OBJ WINE_SRC
  echo "$cpps" | xargs -P "$JOBS" -n 1 sh -c 'clang++ $CXXFLAGS -c -o "$LSC_OBJ/$1.o" "$WINE_SRC/dlls/lsteamclient/$1"' _
  # lstrlenW/lstrcpynA are undefined in the .so with WINE_NO_INLINE_STRING; provide them.
  clang -arch x86_64 -mmacosx-version-min=15.0 -I"$WINE_BUILD/include" -I"$WINE_SRC/include" \
    -D__WINESRC__ -DWINE_UNIX_LIB -fPIC -O2 -c -o "$LSC_OBJ/gluon_compat.o" \
    "$ROOT/components/lsteamclient-compat/compat.c"
  objs=$(echo "$cpps" | sed "s|^|$LSC_OBJ/|; s|$|.o|" | tr '\n' ' ')"$LSC_OBJ/gluon_compat.o"
  clang++ -arch x86_64 -mmacosx-version-min=15.0 -dynamiclib -install_name @rpath/lsteamclient.so \
    -Wl,-rpath,@loader_path/ -o "$OUT/wine/x86_64-unix/lsteamclient.so" \
    $objs "$WINE_BUILD/dlls/ntdll/ntdll.so" -Wl,-undefined,dynamic_lookup
fi
ln -sf lsteamclient.so "$OUT/wine/x86_64-unix/steamclient64.so"

# 3. gluon_bridge.exe (live ActiveProcess PID bridge for Steamworks)
echo "==> gluon_bridge"
x86_64-w64-mingw32-gcc -O2 -Wall -municode -mwindows \
  -o "$OUT/wine/x86_64-windows/gluon_bridge.exe" \
  "$ROOT/components/steam-shim/gluon_bridge.c" -ladvapi32
