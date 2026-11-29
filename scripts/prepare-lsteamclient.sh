#!/bin/bash
# Fetches NotProton's lsteamclient tree (Proton source, built locally, never committed) and copies it into
# the Wine source as dlls/lsteamclient/, so the patched configure (patches/wine-cx/gluon-build.patch)
# can generate its Makefile. Called by scripts/build.sh right after the Wine source is extracted.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WINE_SRC="${WINE_SRC:-$ROOT/third_party/wine-cx}"
NP="$ROOT/third_party/NotProton"
LSC_TREE="$NP/build/lsteamclient"
[ -d "$LSC_TREE" ] || "$NP/lsteamclient/fetch.sh"
mkdir -p "$WINE_SRC/dlls/lsteamclient"
rsync -a --delete "$LSC_TREE/" "$WINE_SRC/dlls/lsteamclient/"
# Wine makedep compiles all SOURCES into PE DLLs; keep only .c in Wine's Makefile.in.
python3 -c '
from pathlib import Path
p = Path("'"$WINE_SRC/dlls/lsteamclient/Makefile.in"'")
p.write_text("\n".join(l for l in p.read_text().splitlines() if ".cpp" not in l) + "\n")
'
