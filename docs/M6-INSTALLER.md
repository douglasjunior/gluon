# M6 — Gluon.app: guided installer (GUI) distributed as a DMG

Status: T0–T3 done and shipped via GitHub Releases (2026-11-30); T4 (clean-account, browser-downloaded DMG test) pending. Owner: coordinator (Claude) + delegated agents.

## Goal
A non-technical user downloads `Gluon-<version>.dmg`, drags **Gluon.app** to Applications, opens it, and a
friendly step-by-step setup (in the spirit of the setup screens of the Longshot / Hookshot recomp
launchers) gets Windows games running from Steam. At the end the user chooses:
- **Install into Steam** (permanent: enabler in Steam.app, Gluon registered as a compatibility tool,
  optionally the Steam Play default), or
- **Open Steam in compatibility mode** (no changes to Steam.app; Steam is launched with the enabler
  injected for this session only).

The app must contain everything needed at runtime, already built for the user's Mac: no Homebrew,
Python, cmake, Xcode or command line tools on the user's machine.

## Constraints (from BRIEF/AGENTS)
- Everything open-source; D3DMetal/GPTK is never bundled: the wizard walks the user through downloading
  it from Apple (a regular setup step) and imports it (`scripts/import-gptk.sh` logic).
- No "Proton", "Steam", "Mac" or "Apple" in artifact names (app = `Gluon.app`, DMG = `Gluon-<ver>.dmg`;
  the internal compat-tool id `gluon_proton` is the documented exception).
- Licenses: ship `LICENSE`, `docs/LICENSES.md` and the LGPL source offer (Wine = CodeWeavers LGPL
  source tarball URL + this repo) inside the app/DMG.
- Reversible: every change to Steam must be undoable from the app (Uninstall / Restore Steam).

## Architecture decisions
1. **App UI**: native SwiftUI app (`components/app/`), universal binary (arm64 + x86_64), macOS 13+.
   Dark custom-chrome window (960x600), first-run hero, top stepper pills, progress task lists,
   change previews and a post-setup Home with a green "Open Steam" button and a "Your games" list.
   The screen-by-screen spec is `docs/M6-UI-SPEC.md`.
2. **Runtime inside the bundle**: `Gluon.app/Contents/Resources/runtime/` = the current `dist/gluon/`
   tree (Wine CX 26.3.0, DXMT, lsteamclient, enabler, overlay shim + glfix, GnuTLS, launcher,
   manifests). The Steam tool link `compatibilitytools.d/gluon_proton` points at it, so the app must
   live in a stable location: the app refuses to install from the DMG / App Translocation and asks to
   be moved to /Applications first.
3. **Python** (superseded: the launcher and `steam-compat-map` are now native Swift in `components/launcher`, and no
   Python ships or is used; the text below is the original plan): the Steam-facing launcher and `steam-compat-map.py` stay Python for
   now; the app embeds a relocatable CPython (python-build-standalone, pinned in `sbom.cdx.json`) and the
   `gluon` entry point becomes a tiny shell wrapper that runs the embedded interpreter. (A later
   milestone may port the launcher to a compiled binary.)
4. **Actions**: the GUI does not shell out to the dev scripts blindly. Each wizard action is a small,
   testable unit (Swift calling the bundled tools): system check, Rosetta install
   (`softwareupdate --install-rosetta --agree-to-license`, needs admin → standard macOS auth prompt),
   GPTK import (drag & drop the downloaded DMG), Steam detection, Install into Steam (link tool,
   enabler + Info.plist + ad-hoc re-sign of Steam.app, optional global default via config.vdf with
   Steam quit), Launch Steam in compatibility mode, Uninstall/Restore. Shared logic currently in
   `scripts/install-steam.sh` / `import-gptk.sh` is reused by bundling those scripts (the user never sees them; `gluon-cli`, a since-removed developer tool, was not shipped)
   (they must run with macOS `/bin/bash` 3.2 only; no Python is used).
5. **Permissions**: modifying `/Applications/Steam.app` needs macOS "App Management" consent for
   Gluon.app (TCC); the wizard explains it and opens the right System Settings pane if denied.
   Quitting/launching Steam uses AppleScript / `open`.
6. **Signing & Gatekeeper**: no Apple Developer ID is assumed → ad-hoc signed app; the DMG includes a
   short "first launch: right-click → Open" note and the wizard handles quarantine on the runtime
   (`xattr -dr com.apple.quarantine` on its own Resources) if needed. If a Developer ID becomes
   available, add `codesign --options runtime` + notarization to the packaging step (user decision).
7. **Size**: strip debug info from the runtime (Wine is built with `-g`), drop dev-only files
   (headers, static libs, tests, build-time tools); target a compressed DMG well under 1 GB.
8. **Packaging**: `scripts/package-app.sh` = `build.sh` → stage runtime → build SwiftUI app
   (`xcodebuild` or `swiftc`) → embed runtime + Python → strip → ad-hoc sign → `hdiutil` DMG with
   background and an /Applications link → `dist/Gluon-<version>.dmg` (+ sha256).

## Wizard steps (v1)
1. **Welcome** — what Gluon does, in one sentence; Continue.
2. **Check your Mac** — Apple Silicon, macOS version, Rosetta 2 (Install button), Steam installed and
   where, enough disk space. Green ticks / one-click fixes.
3. **DirectX 12** — a regular step (every Mac user has an Apple ID): explains in plain words how to
   download Apple's free Game Porting Toolkit, "Open Apple's download page" + drop zone for the DMG
   (also auto-detected in ~/Downloads); "Do this later" is a de-emphasised link and Home then shows it
   as a to-do.
4. **Connect to Steam** — choose: **Install into Steam** (recommended; permanent, reversible, can make
   Gluon the default for Windows-only games) or **Just open Steam in compatibility mode** (nothing
   is changed). Shows exactly what will change before doing it.
5. **Done** — "Open Steam" button + short how-to (right-click a game → Properties → Compatibility, or
   nothing to do if Gluon is the default); link to verified games.

## Work breakdown (delegated)
| # | Task | Agent | Depends on |
|---|---|---|---|
| T0 | Research the Longshot/Hookshot setup UX (screens, copy, layout) → `docs/M6-UI-SPEC.md` with the Gluon screen-by-screen spec | Haiku | — |
| T1 | Relocatable runtime: audit `dist/gluon` for absolute paths and Homebrew/dev dependencies (`otool -L`, scripts), embed python-build-standalone, `gluon` wrapper, bash 3.2 compatibility, strip/size report, `scripts/stage-runtime.sh` | Sonnet | — |
| T2 | SwiftUI app: wizard + manage view + action layer, using T0's spec and T1's runtime layout | Sonnet | T0, T1 |
| T3 | `scripts/package-app.sh`: build, embed, sign, DMG; first-launch/quarantine handling | Sonnet | T1, T2 |
| T4 | End-to-end test on this Mac from the DMG (fresh user flow, both Steam options, uninstall), docs (README, TESTING-STEAM, STATUS, PROGRESS) | Sonnet + user | T3 |

## Backlog (not in M6)
- D3D12 fully open-source path: vkd3d-proton → Vulkan → KosmicKrisp/MoltenVK → Metal (needs Vulkan
  features MoltenVK lacks; revisit with KosmicKrisp / M7). See `docs/STATUS.md`.
- D3D9 via DXVK on MoltenVK (parked: grayscale rendering). See `docs/STATUS.md`.
- ~~Port the Python launcher to a compiled binary~~ — done (`components/launcher`, `98391e9`); the shipped runtime has no embedded Python.
- Developer ID signing + notarization.

## T3 notes (packaging, done 2026-11-30)
`./scripts/package-app.sh [--version X.Y.Z] [--skip-build] [--compression ulmo|ulfo|udzo] [-- <stage-runtime flags>]`
(`PACKAGE_STAGE_FLAGS` env also works, e.g. `--no-strip`). Output: `dist/Gluon-<version>.dmg` + `.sha256`.
- Flow: `build.sh` -> `stage-runtime.sh` -> `build/legal/` (LICENSE, LICENSES.md, SOURCE.txt generated from
  `sbom.cdx.json` + the packaged commit) -> `components/app/build-app.sh --sign-outer-only` (new flag: inner Mach-O that
  already verify are not re-signed; env `GLUON_LEGAL_DIR` copies the legal files into `Contents/Resources/legal`
  before the single outer ad-hoc signature) -> D3DMetal/GPTK find-audit (fails the build) -> `hdiutil create`.
- DMG contents (volume `Gluon <version>`, HFS+): `Gluon.app`, `Applications` symlink, `Licenses/`, `Read me first.txt`
  (EN + PT-BR). Legal files are also inside the app.
- Compression: ULMO (LZMA) by default, because the app requires macOS 13+ and ULMO is readable since 10.15; measured on the
  0.1.0 image: ULMO 154 MB, ULFO (LZFSE) 217 MB, UDZO (zlib) 240 MB, from a 708 MB app. ULMO mounts instantly (decompresses on
  read). `--compression` selects another format.
- No Finder layout (.DS_Store/background): it needs a live Finder via AppleScript, unreliable headless; the readme explains the drag.
- Verification (in the script): `hdiutil verify`, read-only mount, structure, symlink, no D3DMetal, `codesign --verify --deep --strict`.
  Manually checked: a copy of the app with `com.apple.quarantine` set is `rejected` by `spctl --assess --type execute` (expected for
  ad-hoc), while `codesign --verify --deep --strict` passes. `AppLocation.isUnstable` matches `/Volumes/` and `/AppTranslocation/`.
- First-launch flow for users: drag to Applications -> right-click Open (or Privacy & Security -> Open Anyway) -> wizard ->
  allow App Management.
- Open for T4: run the real quarantined flow from a browser-downloaded DMG (macOS 15+ may need Open Anyway; right-click Open may
  be absent); confirm the App Management prompt appears and works for `Steam.app` edits; confirm the in-app "move to Applications"
  path (copy + `xattr -dr`); check the runtime stays valid after the user moves the app; the app is arm64-only; the DMG is not
  notarized (a Developer ID would add `--options runtime` + `notarytool` here).
