#!/bin/bash
# Packages Gluon.app into dist/Gluon-<version>.dmg (+ .sha256).
#
# Usage: ./scripts/package-app.sh [--version X.Y.Z] [--skip-build|--reuse-stage] [--compression ulmo|ulfo|udzo]
#                                 [--no-verify] [--sign <identity>] [--no-notarize]
#                                 [-- <extra scripts/stage-runtime.sh flags>]
#
# Steps: build.sh -> stage-runtime.sh -> legal files -> components/app/build-app.sh -> D3DMetal/GPTK audit -> DMG ->
# (Developer ID) sign, notarize and staple -> sha256 -> verification. See --help for the options, the signing
# environment and docs/RELEASING.md for the release flow.
set -euo pipefail

# shellcheck source=lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

readonly REPO_URL="https://github.com/douglasjunior/gluon"
readonly STAGED_RUNTIME="build/runtime-stage/runtime"

VERSION="0.1.0"
SKIP_BUILD=0
REUSE_STAGE=0
VERIFY=1
COMPRESSION=ulmo
SIGN_ID="${GLUON_SIGN_IDENTITY:-}"
NOTARIZE=1
STAGE_FLAGS=()
read -r -a STAGE_FLAGS <<<"${PACKAGE_STAGE_FLAGS:-}"

# Derived by resolve_signing_mode and later steps.
DEVID=0 NOTARY=0
FMT="" COMMIT="" DIRTY="" EPOCH=""
LEGAL="$ROOT/build/legal" APP="" DMG="" MNT=""
README_EN2="" README_PT2=""

usage() {
  comment_block <<'EOF'
Packages Gluon.app into dist/Gluon-<version>.dmg (+ .sha256).

Usage: ./scripts/package-app.sh [--version X.Y.Z] [--skip-build|--reuse-stage] [--compression ulmo|ulfo|udzo] [--no-verify]
                                [--sign <identity>] [--no-notarize] [-- <extra scripts/stage-runtime.sh flags, e.g. --no-strip>]
  --version      version for Info.plist, volume name and file name (default 0.1.0)
  --skip-build   do not run build.sh: use dist/gluon as it is (for example a prebuilt runtime fetched with
                 scripts/runtime-artifact.sh) and still run stage-runtime.sh with the stage flags
  --reuse-stage  skip build.sh AND stage-runtime.sh: reuse build/runtime-stage/runtime as it is (stage flags ignored)
  --compression  DMG image format: ulmo = LZMA (default; macOS 10.15+, smallest), ulfo = LZFSE (10.11+, fastest to
                 mount), udzo = zlib (any macOS). The app requires macOS 13+, so all three are readable.
  --no-verify    skip the post-build checks (hdiutil verify, mount, structure, codesign)
  --sign         codesign identity (Developer ID Application name or SHA-1). Default: env GLUON_SIGN_IDENTITY; if that is
                 empty too and APPLE_TEAM_ID is set, the "Developer ID Application: ... (<team>)" identity found in the
                 keychains is used. With none of them the build is signed ad hoc (the default, no Apple account needed).
  --no-notarize  sign with Developer ID but skip notarization
  Extra stage flags can also come from the PACKAGE_STAGE_FLAGS environment variable.
  Signing environment: GLUON_SIGN_IDENTITY, APPLE_TEAM_ID, GLUON_REQUIRE_SIGNING=1 (fail instead of falling back to ad hoc
  or skipping notarization). Notarization runs when a Developer ID is used and APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD and
  APPLE_TEAM_ID are all set (xcrun notarytool; credentials are never printed).

Steps: build.sh (incremental; skipped with --skip-build) -> stage-runtime.sh -> legal files (build/legal) -> components/app/build-app.sh
(embeds the runtime and legal files, signs ad hoc or with Developer ID + hardened runtime) -> D3DMetal/GPTK audit -> hdiutil DMG ->
(Developer ID) sign the DMG, notarize it, staple it -> sha256 -> verification.
Needs only macOS base tools plus what build.sh/swift already need. Never installs anything, never touches Steam
or dist/gluon (only reads it).
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --help | -h) usage; exit 0 ;;
      --version) VERSION="$2"; shift ;;
      --skip-build) SKIP_BUILD=1 ;;
      --reuse-stage) SKIP_BUILD=1; REUSE_STAGE=1 ;;
      --compression) COMPRESSION="$2"; shift ;;
      --no-verify) VERIFY=0 ;;
      --sign) SIGN_ID="$2"; shift ;;
      --no-notarize) NOTARIZE=0 ;;
      --) shift; STAGE_FLAGS+=("$@"); break ;;
      *) unknown_argument "$1" ;;
    esac
    shift
  done
  case "$VERSION" in
    *[!0-9A-Za-z.+-]* | "") bad_usage "invalid version: $VERSION" ;;
  esac
  case "$COMPRESSION" in
    ulmo | ulfo | udzo) ;;
    *) bad_usage "invalid --compression: $COMPRESSION" ;;
  esac
  FMT="$(tr '[:lower:]' '[:upper:]' <<< "$COMPRESSION")"
}

# Signing mode: ad hoc by default; Developer ID when an identity is given or found (never prints credentials).
# Sets SIGN_ID (exported as GLUON_SIGN_IDENTITY for build-app.sh), DEVID and NOTARY.
resolve_signing_mode() {
  if [[ -z "$SIGN_ID" && -n "${APPLE_TEAM_ID:-}" ]]; then
    SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep "Developer ID Application: .*($APPLE_TEAM_ID)" | head -1 | grep -Eo '[0-9A-F]{40}' | head -1 || true)"
  fi
  if [[ -z "$SIGN_ID" || "$SIGN_ID" == - ]]; then
    [[ "${GLUON_REQUIRE_SIGNING:-}" != 1 ]] || die "GLUON_REQUIRE_SIGNING=1 but no Developer ID identity was given (--sign, GLUON_SIGN_IDENTITY) or found for APPLE_TEAM_ID"
    SIGN_ID=-
    DEVID=0
    NOTARY=0
    log "Signing mode: ad hoc (no Developer ID identity; the DMG will not be notarized)"
  else
    DEVID=1
    NOTARY=0
    if [[ "$NOTARIZE" == 1 && -n "${APPLE_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" && -n "${APPLE_TEAM_ID:-}" ]]; then
      NOTARY=1
    fi
    if [[ "$NOTARY" == 0 && "$NOTARIZE" == 1 && "${GLUON_REQUIRE_SIGNING:-}" == 1 ]]; then
      die "GLUON_REQUIRE_SIGNING=1 but APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD and APPLE_TEAM_ID are not all set (needed to notarize)"
    fi
    if [[ "$NOTARY" == 1 ]]; then
      log "Signing mode: Developer ID + notarization (team $APPLE_TEAM_ID)"
    else
      log "Signing mode: Developer ID, not notarized"
    fi
  fi
  export GLUON_SIGN_IDENTITY="$SIGN_ID"
}

collect_source_state() {
  COMMIT="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
  DIRTY=""
  if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
    DIRTY=" (+ uncommitted changes in the build tree)"
  fi
  # Reproducible file times for everything we generate: the commit time (or a fixed date outside git).
  EPOCH="$(git log -1 --format=%ct 2>/dev/null || echo 1700000000)"
}

# stamp <files...>: sets the modification time to the commit time.
stamp() { touch -t "$(date -u -r "$EPOCH" +%Y%m%d%H%M.%S)" "$@"; }

# run_teed <log file> <failure message> <command...>: runs the command with its output in the log file and the last
# lines on the terminal. (With pipefail a failing command already ends the script here; the message is a fallback.)
run_teed() {
  local logfile="$1" failure="$2"
  shift 2
  "$@" 2>&1 | tee "$logfile" | tail -5
  [[ "${PIPESTATUS[0]}" == 0 ]] || die "$failure"
}

# 1. Build + stage.
build_and_stage() {
  if [[ "$SKIP_BUILD" == 0 ]]; then
    log "build.sh (incremental)"
    run_teed build/logs/package-build.log "build.sh failed (see build/logs/package-build.log)" ./scripts/build.sh
  fi
  if [[ "$REUSE_STAGE" == 0 ]]; then
    log "stage-runtime.sh ${STAGE_FLAGS[*]:-}"
    run_teed build/logs/package-stage.log "stage-runtime.sh failed (see build/logs/package-stage.log)" \
      ./scripts/stage-runtime.sh ${STAGE_FLAGS[@]+"${STAGE_FLAGS[@]}"}
  else
    [[ -x "$STAGED_RUNTIME/bin/wine" ]] || die "--reuse-stage but build/runtime-stage/runtime is missing"
    if [[ ${#STAGE_FLAGS[@]} -ne 0 ]]; then
      echo "note: --reuse-stage ignores stage flags (${STAGE_FLAGS[*]})"
    fi
  fi
}

# Prints one entry of the source code offer for an SBOM component other than Wine.
print_component_offer() {
  local dep="$1"
  printf '  - %s %s (%s)\n      source : %s\n' "$dep" "$(scripts/deps.sh get "$dep" version)" "$(scripts/deps.sh get "$dep" license)" "$(scripts/deps.sh get "$dep" url)"
  if [[ -n "$(jq -r --arg n "$dep" '.components[] | select(.name == $n) | [.hashes[]? | .content][0] // empty' sbom.cdx.json)" ]]; then
    printf '      sha256 : %s\n' "$(scripts/deps.sh get "$dep" sha256)"
  else
    printf '      commit : %s (git submodule %s)\n' "$(scripts/deps.sh get "$dep" version)" "$(scripts/deps.sh get "$dep" path)"
  fi
}

write_source_offer() {
  local dep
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
  # Components that are not shipped in the app are left out: wine-upstream (optional variant).
  for dep in $(jq -r '.components[].name' sbom.cdx.json); do
    case "$dep" in wine-cx | wine-upstream) continue ;; esac
    print_component_offer "$dep"
  done
  echo
  echo "lsteamclient (compiled binaries in Gluon.app/Contents/Resources/runtime/lib/wine/):"
  echo "  Built from ValveSoftware/Proton lsteamclient (proton-lsteamclient above) with Gluon's patches in"
  echo "  patches/lsteamclient/ and helpers in components/lsteamclient-compat/. Distributed under the Steamworks SDK"
  echo "  License shipped with that source plus LGPL-2.1-or-later for Wine-derived files (see LICENSES.md and"
  echo "  docs/adr/0033-lsteamclient-redistribution-and-licensing.md)."
  echo
  echo "Components with their own source offers: Wine's LGPL libraries (including DXMT and vkd3d-proton) may be"
  echo "relinked/replaced: they are separate dynamic libraries / DLLs inside Gluon.app/Contents/Resources/runtime/."
  echo
  echo "Not included, never redistributed: Apple's Game Porting Toolkit / D3DMetal (users import their own copy),"
  echo "Steam, Rosetta 2."
}

# 2. Legal files.
generate_legal_files() {
  log "Generating legal files"
  rm -rf "$LEGAL"
  mkdir -p "$LEGAL"
  cp LICENSE "$LEGAL/LICENSE"
  cp docs/LICENSES.md "$LEGAL/LICENSES.md"
  write_source_offer >"$LEGAL/SOURCE.txt"
  stamp "$LEGAL"/*
}

# 3. App.
build_app() {
  log "Building Gluon.app $VERSION"
  run_teed build/logs/package-app.log "build-app.sh failed (see build/logs/package-app.log)" \
    env GLUON_SIGN_IDENTITY="$SIGN_ID" GLUON_LEGAL_DIR="$LEGAL" ./components/app/build-app.sh --version "$VERSION" --sign-outer-only
  APP="$ROOT/build/app/Gluon.app"
  [[ -d "$APP/Contents/Resources/legal" ]] || die "legal files missing in the app"
}

# 4. Audit: proprietary graphics files must never ship.
audit_app() {
  local bad
  log "Auditing for D3DMetal / GPTK files"
  bad="$(find "$APP" \( -iname '*d3dmetal*' -o -iname 'libd3dshared*' \) -print)"
  [[ -z "$bad" ]] || { echo "$bad" >&2; die "D3DMetal/GPTK files found inside Gluon.app"; }
  [[ ! -e "$APP/Contents/Resources/runtime/lib/gptk" ]] || die "lib/gptk found inside Gluon.app"
}

# Sets README_EN2 and README_PT2, step 2 of the disk image's "Read me first" in English and Portuguese: notarized
# builds only ask for a confirmation, others need the Gatekeeper bypass.
readme_open_step() {
  if [[ "$NOTARY" == 1 ]]; then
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
}

# write_readme <file>: the bilingual "Read me first.txt" of the disk image.
write_readme() {
  readme_open_step
  cat >"$1" <<EOF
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
}

# 5a. Disk image contents and the DMG itself.
create_dmg() {
  local vol="Gluon $VERSION" stage_dir="$ROOT/build/dmg/stage"
  DMG="$ROOT/dist/Gluon-$VERSION.dmg"
  log "Assembling the disk image contents ($vol)"
  rm -rf "$ROOT/build/dmg"
  mkdir -p "$stage_dir"
  ditto "$APP" "$stage_dir/Gluon.app"
  ln -s /Applications "$stage_dir/Applications"
  ditto "$LEGAL" "$stage_dir/Licenses"
  write_readme "$stage_dir/Read me first.txt"
  stamp "$stage_dir/Read me first.txt"
  # No Finder window layout (.DS_Store/background): it needs a GUI Finder session via AppleScript, which is not
  # reliable headless. The disk image opens in default icon view; "Read me first.txt" explains the drag.

  log "Creating $DMG ($FMT)"
  rm -f "$DMG" "$DMG.sha256" "$ROOT/build/dmg/tmp.dmg"
  hdiutil create -quiet -srcfolder "$stage_dir" -volname "$vol" -fs HFS+ -format "$FMT" -ov "$DMG"
}

# 5b. Notarizes the DMG and prints the notary log on failure. The credentials are passed to notarytool, never echoed.
notarize_dmg() {
  local notary_json="$ROOT/build/logs/notarytool-submit.json" status id
  xcrun notarytool submit "$DMG" --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID" \
    --wait --output-format json >"$notary_json" || true
  status="$(jq -r '.status // empty' "$notary_json" 2>/dev/null || true)"
  if [[ "$status" != Accepted ]]; then
    id="$(jq -r '.id // empty' "$notary_json" 2>/dev/null || true)"
    if [[ -n "$id" ]]; then
      xcrun notarytool log "$id" --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID" >&2 || true
    fi
    die "notarization failed (status: ${status:-unknown}; see $notary_json)"
  fi
}

# 5c. Signs, notarizes and staples the DMG (Developer ID only) and writes its checksum.
sign_and_notarize_dmg() {
  if [[ "$DEVID" == 1 ]]; then
    log "Signing the disk image"
    codesign --force --timestamp --sign "$SIGN_ID" "$DMG" || die "could not sign the DMG"
  fi
  if [[ "$NOTARY" == 1 ]]; then
    # The DMG is notarized once: the ticket covers the Gluon.app inside it (Gatekeeper fetches the app's ticket online),
    # so only the DMG is stapled.
    log "Notarizing the disk image (this can take several minutes)"
    notarize_dmg
    log "Stapling the notarization ticket to the disk image"
    xcrun stapler staple "$DMG" || die "stapler staple failed"
  fi
  # After stapling: stapling changes the file.
  (cd "$ROOT/dist" && shasum -a 256 "Gluon-$VERSION.dmg" >"Gluon-$VERSION.dmg.sha256")
}

detach_dmg() { hdiutil detach -quiet -force "$MNT" >/dev/null 2>&1 || true; }

# Checks of the Developer ID signature of the app inside the mounted DMG.
verify_developer_id() {
  local csinfo
  log "Developer ID checks on the mounted app"
  csinfo="$(codesign -dv "$MNT/Gluon.app" 2>&1)"
  if [[ -n "${APPLE_TEAM_ID:-}" ]]; then
    grep -q "^TeamIdentifier=$APPLE_TEAM_ID\$" <<< "$csinfo" || die "app TeamIdentifier is not $APPLE_TEAM_ID"
  else
    grep -Eq '^TeamIdentifier=[A-Z0-9]+$' <<< "$csinfo" || die "app has no TeamIdentifier"
  fi
  grep -Eq '^CodeDirectory .*flags=0x[0-9a-f]+\(.*runtime' <<< "$csinfo" || die "app lacks the hardened runtime flag"
}

# 6. Verification: the image is sound, mounts, has the expected structure and its app is correctly signed.
verify_dmg() {
  local p
  log "hdiutil verify"
  hdiutil verify -quiet "$DMG" || die "hdiutil verify failed"
  MNT="$ROOT/build/dmg/mnt"
  mkdir -p "$MNT"
  log "Mounting read-only at $MNT"
  hdiutil attach -readonly -nobrowse -noautoopen -noverify -mountpoint "$MNT" "$DMG" >/dev/null
  trap detach_dmg EXIT
  for p in "Gluon.app/Contents/MacOS/Gluon" "Gluon.app/Contents/Resources/runtime/bin/wine" \
    "Gluon.app/Contents/Resources/legal/SOURCE.txt" "Licenses/LICENSE" "Licenses/LICENSES.md" \
    "Licenses/SOURCE.txt" "Read me first.txt"; do
    [[ -e "$MNT/$p" ]] || die "missing in the DMG: $p"
  done
  [[ "$(readlink "$MNT/Applications")" == /Applications ]] || die "Applications symlink missing in the DMG"
  [[ -z "$(find "$MNT" \( -iname '*d3dmetal*' -o -iname 'libd3dshared*' \) -print | head -1)" ]] || die "D3DMetal files in the DMG"
  log "codesign --verify --deep --strict on the mounted app"
  codesign --verify --deep --strict "$MNT/Gluon.app" || die "codesign verification failed"
  if [[ "$DEVID" == 1 ]]; then
    verify_developer_id
  fi
  if [[ "$NOTARY" == 1 ]]; then
    log "Notarization checks (stapler, spctl)"
    xcrun stapler validate "$DMG" || die "stapler validate failed"
    spctl -a -t open --context context:primary-signature -vv "$DMG" || die "spctl rejects the DMG"
    spctl --assess --type execute -vv "$MNT/Gluon.app" || die "spctl rejects the app"
  fi
  hdiutil detach -quiet "$MNT"
  trap - EXIT
}

report_result() {
  log "App : $(du -sh "$APP" | cut -f1) ($APP)"
  log "DMG : $(du -h "$DMG" | cut -f1) ($DMG, $FMT)"
  log "SHA : $(cat "$DMG.sha256")"
}

main() {
  parse_args "$@"
  cd "$ROOT"
  mkdir -p build/logs dist
  resolve_signing_mode
  collect_source_state
  build_and_stage
  generate_legal_files
  build_app
  audit_app
  create_dmg
  sign_and_notarize_dmg
  if [[ "$VERIFY" == 1 ]]; then
    verify_dmg
  fi
  report_result
}

main "$@"
