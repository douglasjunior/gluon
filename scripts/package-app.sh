#!/bin/bash
# Packages Gluon.app into dist/Gluon-<version>.dmg (+ .sha256).
#
# Usage: ./scripts/package-app.sh [--version X.Y.Z] [--skip-build|--reuse-stage] [--compression ulmo|ulfo|udzo] [--no-verify]
#                                 [--sign <identity>] [--no-notarize] [-- <extra scripts/stage-runtime.sh flags, e.g. --no-strip>]
#   --version      version for Info.plist, volume name and file name (default 0.1.0)
#   --skip-build   do not run build.sh: use dist/gluon as it is (for example a prebuilt runtime fetched with
#                  scripts/runtime-artifact.sh) and still run stage-runtime.sh with the stage flags
#   --reuse-stage  skip build.sh AND stage-runtime.sh: reuse build/runtime-stage/runtime as it is (stage flags ignored)
#   --compression  DMG image format: ulmo = LZMA (default; macOS 10.15+, smallest), ulfo = LZFSE (10.11+, fastest to
#                  mount), udzo = zlib (any macOS). The app requires macOS 13+, so all three are readable.
#   --no-verify    skip the post-build checks (hdiutil verify, mount, structure, codesign)
#   --sign         codesign identity (Developer ID Application name or SHA-1). Default: env GLUON_SIGN_IDENTITY; if that is
#                  empty too and APPLE_TEAM_ID is set, the "Developer ID Application: ... (<team>)" identity found in the
#                  keychains is used. With none of them the build is signed ad hoc (the default, no Apple account needed).
#   --no-notarize  sign with Developer ID but skip notarization
#   Extra stage flags can also come from the PACKAGE_STAGE_FLAGS environment variable.
#   Signing environment: GLUON_SIGN_IDENTITY, APPLE_TEAM_ID, GLUON_REQUIRE_SIGNING=1 (fail instead of falling back to ad hoc
#   or skipping notarization). Notarization runs when a Developer ID is used and APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD and
#   APPLE_TEAM_ID are all set (xcrun notarytool; credentials are never printed).
#
# Steps: build.sh (incremental; skipped with --skip-build) -> stage-runtime.sh -> legal files (build/legal) -> components/app/build-app.sh
# (embeds the runtime and legal files, signs ad hoc or with Developer ID + hardened runtime) -> D3DMetal/GPTK audit -> hdiutil DMG ->
# (Developer ID) sign the DMG, notarize it, staple it -> sha256 -> verification.
# Needs only macOS base tools plus what build.sh/swift already need. Never installs anything, never touches Steam
# or dist/gluon (only reads it).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="0.1.0"; SKIP_BUILD=0; REUSE_STAGE=0; VERIFY=1; COMP=ulmo
SIGN_ID="${GLUON_SIGN_IDENTITY:-}"; NOTARIZE=1
STAGE_FLAGS=(${PACKAGE_STAGE_FLAGS:-})
while [ $# -gt 0 ]; do
  case "$1" in
    --help|-h) sed -n '2,26p' "$0"; exit 0 ;;
    --version) VERSION="$2"; shift ;;
    --skip-build) SKIP_BUILD=1 ;;
    --reuse-stage) SKIP_BUILD=1; REUSE_STAGE=1 ;;
    --compression) COMP="$2"; shift ;;
    --no-verify) VERIFY=0 ;;
    --sign) SIGN_ID="$2"; shift ;;
    --no-notarize) NOTARIZE=0 ;;
    --) shift; STAGE_FLAGS+=("$@"); break ;;
    *) echo "unknown argument: $1 (see --help)" >&2; exit 2 ;;
  esac
  shift
done
case "$VERSION" in *[!0-9A-Za-z.+-]*|"") echo "invalid version: $VERSION" >&2; exit 2 ;; esac
case "$COMP" in ulmo|ulfo|udzo) ;; *) echo "invalid --compression: $COMP" >&2; exit 2 ;; esac
FMT="$(echo "$COMP" | tr a-z A-Z)"

log() { echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }
cd "$ROOT"
mkdir -p build/logs dist

# Signing mode: ad hoc by default; Developer ID when an identity is given or found (never prints credentials).
if [ -z "$SIGN_ID" ] && [ -n "${APPLE_TEAM_ID:-}" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep "Developer ID Application: .*($APPLE_TEAM_ID)" | head -1 | grep -Eo '[0-9A-F]{40}' | head -1 || true)"
fi
if [ -z "$SIGN_ID" ] || [ "$SIGN_ID" = - ]; then
  [ "${GLUON_REQUIRE_SIGNING:-}" != 1 ] || die "GLUON_REQUIRE_SIGNING=1 but no Developer ID identity was given (--sign, GLUON_SIGN_IDENTITY) or found for APPLE_TEAM_ID"
  SIGN_ID=-; DEVID=0; NOTARY=0
  log "Signing mode: ad hoc (no Developer ID identity; the DMG will not be notarized)"
else
  DEVID=1; NOTARY=0
  if [ "$NOTARIZE" = 1 ] && [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ]; then NOTARY=1; fi
  if [ "$NOTARY" = 0 ] && [ "$NOTARIZE" = 1 ] && [ "${GLUON_REQUIRE_SIGNING:-}" = 1 ]; then
    die "GLUON_REQUIRE_SIGNING=1 but APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD and APPLE_TEAM_ID are not all set (needed to notarize)"
  fi
  if [ "$NOTARY" = 1 ]; then log "Signing mode: Developer ID + notarization (team $APPLE_TEAM_ID)"
  else log "Signing mode: Developer ID, not notarized"; fi
fi
export GLUON_SIGN_IDENTITY="$SIGN_ID"

REPO_URL="https://github.com/douglasjunior/gluon"
COMMIT="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
DIRTY=""; [ -z "$(git status --porcelain 2>/dev/null)" ] || DIRTY=" (+ uncommitted changes in the build tree)"
# Reproducible file times for everything we generate: the commit time (or a fixed date outside git).
EPOCH="$(git log -1 --format=%ct 2>/dev/null || echo 1700000000)"
stamp() { touch -t "$(date -u -r "$EPOCH" +%Y%m%d%H%M.%S)" "$@"; }

# 1. Build + stage ------------------------------------------------------------------------------------------------
if [ "$SKIP_BUILD" = 0 ]; then
  log "build.sh (incremental)"
  ./scripts/build.sh 2>&1 | tee build/logs/package-build.log | tail -5
  [ "${PIPESTATUS[0]}" = 0 ] || die "build.sh failed (see build/logs/package-build.log)"
fi
if [ "$REUSE_STAGE" = 0 ]; then
  log "stage-runtime.sh ${STAGE_FLAGS[*]:-}"
  ./scripts/stage-runtime.sh ${STAGE_FLAGS[@]+"${STAGE_FLAGS[@]}"} 2>&1 | tee build/logs/package-stage.log | tail -5
  [ "${PIPESTATUS[0]}" = 0 ] || die "stage-runtime.sh failed (see build/logs/package-stage.log)"
else
  [ -x build/runtime-stage/runtime/bin/wine ] || die "--reuse-stage but build/runtime-stage/runtime is missing"
  [ ${#STAGE_FLAGS[@]} -eq 0 ] || echo "note: --reuse-stage ignores stage flags (${STAGE_FLAGS[*]})"
fi

# 2. Legal files --------------------------------------------------------------------------------------------------
log "Generating legal files"
LEGAL="$ROOT/build/legal"
rm -rf "$LEGAL"; mkdir -p "$LEGAL"
cp LICENSE "$LEGAL/LICENSE"
cp docs/LICENSES.md "$LEGAL/LICENSES.md"
{
  echo "Gluon $VERSION - source code offer"
  echo "=================================="
  echo
  echo "Gluon is free software (GPL-3.0-or-later; see LICENSE). It bundles LGPL and other open-source components"
  echo "(see LICENSES.md). The complete corresponding source of everything below is available at no charge from the"
  echo "locations listed here. Build instructions: README.md and scripts/build.sh in the repository."
  echo
  echo "Gluon (this package)"
  echo "  Repository : $REPO_URL"
  echo "  Commit     : $COMMIT$DIRTY"
  echo "  Source     : $REPO_URL/tree/$COMMIT"
  echo "  Archive    : $REPO_URL/archive/$COMMIT.tar.gz"
  echo "  Includes the patches applied to Wine (patches/), the launcher, the enabler glue and this app."
  echo "  If you cannot download from these locations, write to the project via $REPO_URL/issues and the source"
  echo "  will be provided on request."
  echo
  echo "Wine (LGPL-2.1-or-later), with Gluon's patches from patches/wine-cx/"
  echo "  Built from the CodeWeavers LGPL Wine source of CrossOver 26.3.0 (sources/wine). No CrossOver binaries are"
  echo "  included in Gluon."
  echo "  Tarball    : $(scripts/deps.sh get wine-cx url)"
  echo "  SHA-256    : $(scripts/deps.sh get wine-cx sha256)"
  echo
  echo "Other bundled third-party components (from sbom.cdx.json and the git submodules)"
  # Components that are not shipped in the app are left out: wine-upstream (optional variant). lsteamclient (Valve's source) is built locally, see LICENSES.md.
  for dep in $(jq -r '.components[].name' sbom.cdx.json); do
    case "$dep" in wine-cx|wine-upstream) continue ;; esac
    printf '  - %s %s (%s)\n      source : %s\n' "$dep" "$(scripts/deps.sh get "$dep" version)" "$(scripts/deps.sh get "$dep" license)" "$(scripts/deps.sh get "$dep" url)"
    if [ -n "$(jq -r --arg n "$dep" '.components[] | select(.name == $n) | [.hashes[]? | .content][0] // empty' sbom.cdx.json)" ]; then
      printf '      sha256 : %s\n' "$(scripts/deps.sh get "$dep" sha256)"
    else
      printf '      commit : %s (git submodule %s)\n' "$(scripts/deps.sh get "$dep" version)" "$(scripts/deps.sh get "$dep" path)"
    fi
  done
  echo
  echo "Components with their own source offers: Wine's LGPL libraries (including DXMT and vkd3d-proton) may be"
  echo "relinked/replaced: they are separate dynamic libraries / DLLs inside Gluon.app/Contents/Resources/runtime/."
  echo
  echo "Not included, never redistributed: Apple's Game Porting Toolkit / D3DMetal (users import their own copy),"
  echo "Steam, Rosetta 2."
} >"$LEGAL/SOURCE.txt"
stamp "$LEGAL"/*

# 3. App ----------------------------------------------------------------------------------------------------------
log "Building Gluon.app $VERSION"
GLUON_SIGN_IDENTITY="$SIGN_ID" GLUON_LEGAL_DIR="$LEGAL" ./components/app/build-app.sh --version "$VERSION" --sign-outer-only \
  2>&1 | tee build/logs/package-app.log | tail -5
[ "${PIPESTATUS[0]}" = 0 ] || die "build-app.sh failed (see build/logs/package-app.log)"
APP="$ROOT/build/app/Gluon.app"
[ -d "$APP/Contents/Resources/legal" ] || die "legal files missing in the app"

# 4. Audit: proprietary graphics files must never ship ---------------------------------------------------------------
log "Auditing for D3DMetal / GPTK files"
bad="$(find "$APP" \( -iname '*d3dmetal*' -o -iname 'libd3dshared*' \) -print)"
[ -z "$bad" ] || { echo "$bad" >&2; die "D3DMetal/GPTK files found inside Gluon.app"; }
[ ! -e "$APP/Contents/Resources/runtime/lib/gptk" ] || die "lib/gptk found inside Gluon.app"

# 5. DMG ----------------------------------------------------------------------------------------------------------
VOL="Gluon $VERSION"
DMG="$ROOT/dist/Gluon-$VERSION.dmg"
STAGE="$ROOT/build/dmg/stage"
log "Assembling the disk image contents ($VOL)"
rm -rf "$ROOT/build/dmg"; mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Gluon.app"
ln -s /Applications "$STAGE/Applications"
ditto "$LEGAL" "$STAGE/Licenses"
if [ "$NOTARY" = 1 ]; then
  README_EN2='2. Open Gluon from Applications. macOS asks you to confirm opening an app downloaded from the internet:
   click "Open".'
  README_PT2='2. Abra o Gluon pela pasta Aplicativos. O macOS pede para confirmar a abertura de um app baixado da
   internet: clique em "Abrir".'
else
  README_EN2='2. Open Gluon from Applications. Because Gluon is open source and not notarized by Apple, macOS blocks the
   first launch:
     - Right-click (or Control-click) Gluon.app, choose "Open", then click "Open" again; or
     - open System Settings > Privacy & Security, scroll down, click "Open Anyway" next to Gluon, and confirm.
   (On macOS 15 and later the right-click shortcut may not show an "Open" button: use "Open Anyway" instead.)
   You only need to do this once.'
  README_PT2='2. Abra o Gluon pela pasta Aplicativos. Como o Gluon e de codigo aberto e nao e notarizado pela Apple, o macOS
   bloqueia a primeira abertura:
     - Clique com o botao direito (ou Control+clique) em Gluon.app, escolha "Abrir" e clique em "Abrir" de novo; ou
     - abra Ajustes do Sistema > Privacidade e Seguranca, role ate o fim, clique em "Abrir Mesmo Assim" ao lado
       do Gluon e confirme.
   (No macOS 15 ou posterior o atalho do botao direito pode nao mostrar o botao "Abrir": use "Abrir Mesmo Assim".)
   Isso so e necessario uma vez.'
fi
cat >"$STAGE/Read me first.txt" <<EOF
GLUON $VERSION
==============

ENGLISH
-------
1. Drag "Gluon" onto the "Applications" folder in this window. Do not run it from the disk image.
${README_EN2}
3. Follow the setup. Gluon will ask for permission to manage apps (App Management): this is how it can set up
   Steam. Allow it in System Settings > Privacy & Security > App Management if asked.
4. Gluon never changes Steam without telling you, and everything can be undone from the app.

The "Licenses" folder contains the license texts and the source code offer.
Project: https://github.com/douglasjunior/gluon

PORTUGUES (BRASIL)
------------------
1. Arraste o "Gluon" para a pasta "Applications" (Aplicativos) nesta janela. Nao execute a partir da imagem de disco.
${README_PT2}
3. Siga a configuracao. O Gluon pedira permissao para gerenciar apps (Gerenciamento de Apps): e assim que ele
   consegue configurar o Steam. Se pedido, permita em Ajustes do Sistema > Privacidade e Seguranca >
   Gerenciamento de Apps.
4. O Gluon nunca altera o Steam sem avisar, e tudo pode ser desfeito pelo proprio app.

A pasta "Licenses" contem os textos das licencas e a oferta de codigo-fonte.
Projeto: https://github.com/douglasjunior/gluon
EOF
stamp "$STAGE/Read me first.txt"
# No Finder window layout (.DS_Store/background): it needs a GUI Finder session via AppleScript, which is not
# reliable headless. The disk image opens in default icon view; "Read me first.txt" explains the drag.

log "Creating $DMG ($FMT)"
rm -f "$DMG" "$DMG.sha256" "$ROOT/build/dmg/tmp.dmg"
hdiutil create -quiet -srcfolder "$STAGE" -volname "$VOL" -fs HFS+ -format "$FMT" -ov "$DMG"

if [ "$DEVID" = 1 ]; then
  log "Signing the disk image"
  codesign --force --timestamp --sign "$SIGN_ID" "$DMG" || die "could not sign the DMG"
fi
if [ "$NOTARY" = 1 ]; then
  # The DMG is notarized once: the ticket covers the Gluon.app inside it (Gatekeeper fetches the app's ticket online),
  # so only the DMG is stapled.
  log "Notarizing the disk image (this can take several minutes)"
  NOTARY_JSON="$ROOT/build/logs/notarytool-submit.json"
  xcrun notarytool submit "$DMG" --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID" \
    --wait --output-format json >"$NOTARY_JSON" || true
  NOTARY_STATUS="$(jq -r '.status // empty' "$NOTARY_JSON" 2>/dev/null || true)"
  if [ "$NOTARY_STATUS" != Accepted ]; then
    NOTARY_ID="$(jq -r '.id // empty' "$NOTARY_JSON" 2>/dev/null || true)"
    if [ -n "$NOTARY_ID" ]; then
      xcrun notarytool log "$NOTARY_ID" --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID" >&2 || true
    fi
    die "notarization failed (status: ${NOTARY_STATUS:-unknown}; see $NOTARY_JSON)"
  fi
  log "Stapling the notarization ticket to the disk image"
  xcrun stapler staple "$DMG" || die "stapler staple failed"
fi
# After stapling: stapling changes the file.
( cd "$ROOT/dist" && shasum -a 256 "Gluon-$VERSION.dmg" >"Gluon-$VERSION.dmg.sha256" )

# 6. Verification -------------------------------------------------------------------------------------------------
if [ "$VERIFY" = 1 ]; then
  log "hdiutil verify"
  hdiutil verify -quiet "$DMG" || die "hdiutil verify failed"
  MNT="$ROOT/build/dmg/mnt"; mkdir -p "$MNT"
  log "Mounting read-only at $MNT"
  hdiutil attach -readonly -nobrowse -noautoopen -noverify -mountpoint "$MNT" "$DMG" >/dev/null
  trap 'hdiutil detach -quiet -force "$MNT" >/dev/null 2>&1 || true' EXIT
  for p in "Gluon.app/Contents/MacOS/Gluon" "Gluon.app/Contents/Resources/runtime/bin/wine" \
           "Gluon.app/Contents/Resources/legal/SOURCE.txt" "Licenses/LICENSE" "Licenses/LICENSES.md" \
           "Licenses/SOURCE.txt" "Read me first.txt"; do
    [ -e "$MNT/$p" ] || die "missing in the DMG: $p"
  done
  [ "$(readlink "$MNT/Applications")" = /Applications ] || die "Applications symlink missing in the DMG"
  [ -z "$(find "$MNT" \( -iname '*d3dmetal*' -o -iname 'libd3dshared*' \) -print | head -1)" ] || die "D3DMetal files in the DMG"
  log "codesign --verify --deep --strict on the mounted app"
  codesign --verify --deep --strict "$MNT/Gluon.app" || die "codesign verification failed"
  if [ "$DEVID" = 1 ]; then
    log "Developer ID checks on the mounted app"
    csinfo="$(codesign -dv "$MNT/Gluon.app" 2>&1)"
    if [ -n "${APPLE_TEAM_ID:-}" ]; then
      echo "$csinfo" | grep -q "^TeamIdentifier=$APPLE_TEAM_ID\$" || die "app TeamIdentifier is not $APPLE_TEAM_ID"
    else
      echo "$csinfo" | grep -Eq '^TeamIdentifier=[A-Z0-9]+$' || die "app has no TeamIdentifier"
    fi
    echo "$csinfo" | grep -Eq '^CodeDirectory .*flags=0x[0-9a-f]+\(.*runtime' || die "app lacks the hardened runtime flag"
  fi
  if [ "$NOTARY" = 1 ]; then
    log "Notarization checks (stapler, spctl)"
    xcrun stapler validate "$DMG" || die "stapler validate failed"
    spctl -a -t open --context context:primary-signature -vv "$DMG" || die "spctl rejects the DMG"
    spctl --assess --type execute -vv "$MNT/Gluon.app" || die "spctl rejects the app"
  fi
  hdiutil detach -quiet "$MNT"; trap - EXIT
fi

log "App : $(du -sh "$APP" | cut -f1) ($APP)"
log "DMG : $(du -h "$DMG" | cut -f1) ($DMG, $FMT)"
log "SHA : $(cat "$DMG.sha256")"
