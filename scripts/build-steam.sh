#!/bin/bash
# Builds the Gluon enabler dylib, lsteamclient (PE + Unix), and steam-shim into dist/gluon/.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist/gluon"
OUT="$DIST/lib"
WINE_SRC="$ROOT/third_party/wine"
WINE_BUILD="$ROOT/build/wine"
NP="$ROOT/third_party/NotProton"
JOBS="$(sysctl -n hw.ncpu)"
export PATH="/opt/homebrew/opt/bison/bin:/opt/homebrew/opt/flex/bin:$PATH"
mkdir -p "$OUT" "$ROOT/build/enabler"

# 1. Enabler dylib (universal arm64 + x86_64)
echo "==> enabler"
if [ -d "$NP/vendor/dobby" ]; then
  [ -f "$NP/build/dobby/libdobby.a" ] || make -C "$NP" dobby >/dev/null
  make -C "$NP" dylib >/dev/null
  cp -f "$NP/out/notproton.dylib" "$OUT/libgluon_enabler.dylib"
  install_name_tool -id @rpath/libgluon_enabler.dylib "$OUT/libgluon_enabler.dylib"
  codesign -f -s - "$OUT/libgluon_enabler.dylib" >/dev/null 2>&1
  mkdir -p "$DIST/share/signatures/macos.arm64"
  cp -f "$NP/signatures/macos.arm64/"*.json "$DIST/share/signatures/macos.arm64/"
else
  for arch in arm64 x86_64; do
    clang -arch "$arch" -mmacosx-version-min=13.0 -std=c17 -O2 -Wall -Wextra -Werror -fPIC -dynamiclib \
      -install_name @rpath/libgluon_enabler.dylib \
      -o "$ROOT/build/enabler/enabler.$arch.dylib" "$ROOT/components/enabler/enabler.c"
  done
  lipo -create -output "$OUT/libgluon_enabler.dylib" "$ROOT/build/enabler"/enabler.{arm64,x86_64}.dylib
fi

[ -d "$WINE_BUILD" ] || { echo "WARN: build/wine missing, skipping lsteamclient/steam-shim"; exit 0; }

# 2. lsteamclient
LSC_TREE="$NP/build/lsteamclient"
[ -d "$LSC_TREE" ] || "$NP/lsteamclient/fetch.sh"
[ -f "$NP/steam-shim/proton-headers/openvr/headers/openvr.h" ] || "$NP/steam-shim/fetch-headers.sh"

mkdir -p "$WINE_SRC/dlls/lsteamclient" "$WINE_SRC/programs/steam.exe"
rsync -a --delete "$LSC_TREE/" "$WINE_SRC/dlls/lsteamclient/"
# Wine 11 makedep compiles all SOURCES into PE DLLs; keep only .c in Wine's Makefile.in.
python3 -c '
from pathlib import Path
p = Path("'"$WINE_SRC/dlls/lsteamclient/Makefile.in"'")
p.write_text("\n".join(l for l in p.read_text().splitlines() if ".cpp" not in l) + "\n")
'
rsync -a --exclude build.sh --exclude fetch-headers.sh "$NP/steam-shim/" "$WINE_SRC/programs/steam.exe/"

if [ ! -f "$WINE_BUILD/dlls/lsteamclient/Makefile" ]; then
  (cd "$WINE_BUILD" && ./config.status Makefile >/dev/null)
fi

if [ ! -f "$OUT/wine/x86_64-windows/lsteamclient.dll" ] || [ ! -f "$OUT/wine/i386-windows/lsteamclient.dll" ]; then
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

if [ ! -f "$OUT/wine/x86_64-unix/lsteamclient.so" ]; then
  echo "==> lsteamclient (unix x86_64)"
  LSC_OBJ="$ROOT/build/lsteamclient-unix"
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
