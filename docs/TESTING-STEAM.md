# Testing Gluon in Steam (manual validation)

These steps modify files under your Steam directory and require your confirmation.
You can run the guided installer script or follow the manual steps below.

## Before you start: what each graphics API needs
- **DirectX 12 (high priority for most modern games):** import Apple's Game Porting Toolkit (D3DMetal).
  1. Run `./scripts/import-gptk.sh --open` (opens `https://developer.apple.com/download/all/?q=game`).
  2. Download the **"Evaluation environment for Windows games"** `.dmg` with your Apple ID:
     - **Recommended (macOS 27+):** **Game Porting Toolkit 4.0** (e.g., `4.0 beta 3`) for Metal 4 & latest DX12.
     - **Stable fallback:** **Game Porting Toolkit 3.0**.
  3. Run `./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg`.
- **DirectX 11:** uses **DXMT** (included in `dist/gluon/`, works out of the box).
- **DirectX 9 / 10 & Vulkan:** `wined3d` works out of the box for D3D9; DXVK / vkd3d-proton require
  KosmicKrisp + Wine Vulkan support (see [docs/STATUS.md](STATUS.md)).

## Option 0 — Gluon.app from the DMG (end-user flow)
```bash
./scripts/package-app.sh            # -> dist/Gluon-<version>.dmg (+ .sha256)
```
1. Open the DMG and drag **Gluon** to **Applications** (never test from `/Volumes/...`: the app detects the disk
   image / App Translocation and asks to be moved first).
2. First launch (ad-hoc signed, not notarized): right-click `Gluon.app` → **Open** → **Open**, or System Settings →
   Privacy & Security → **Open Anyway**. A quarantined download is rejected by `spctl` until then (expected).
   For repeat tests without the dialog: `xattr -dr com.apple.quarantine /Applications/Gluon.app`.
3. Run the wizard; allow **App Management** when macOS asks (needed to modify `Steam.app`). Choose **Install into
   Steam** or **Open Steam in compatibility mode**.

## Option A — Guided CLI (recommended)
Run the interactive menu or step-by-step setup wizard:
```bash
./gluon-cli setup
```
Or preview/apply Steam registration directly:
```bash
./gluon-cli install-steam --dry-run
./gluon-cli install-steam
```

## Option B — Manual or non-modifying launch
```bash
mkdir -p "$HOME/Library/Application Support/Steam/compatibilitytools.d"
ln -sfn "$PWD/dist/gluon" "$HOME/Library/Application Support/Steam/compatibilitytools.d/gluon_proton"
```
Steam only lists compatibility tools for Windows games when Steam Play is enabled in the client by an
enabler dylib (`dist/gluon/lib/libgluon_enabler.dylib`). Because `Steam.app` ships with macOS Hardened
Runtime, `./scripts/install-steam.sh` backs up `Info.plist`, installs `libgluon_enabler.dylib`, and
ad-hoc re-signs `Steam.app` (run it from your own Terminal so macOS App Management allows updating
`/Applications/Steam.app`; undo anytime with `./scripts/install-steam.sh --uninstall-enabler`).
If you prefer not to modify `Steam.app`, try `./gluon-cli launch-steam`.

## Optional: register "Gluon (Wine 11)" (upstream Wine 11)
```bash
./scripts/build.sh --wine=upstream                 # builds dist/gluon-wine11 (long; log in build/logs/)
GLUON_DIST=dist/gluon-wine11 ./scripts/smoke.sh    # expected: ver PASS, D3D11 via DXMT PASS, D3D12 via D3DMetal SKIP
./scripts/install-steam.sh --with-wine11 --skip-gptk   # links compatibilitytools.d/gluon_proton_wine11 (consent-gated)
./scripts/install-steam.sh --uninstall-wine11      # removes only that symlink
```
Restart Steam afterwards. This variant has no msync and no D3DMetal (DirectX 12 via GPTK is unsupported there); use it for D3D9/D3D11 games that behave better on stock Wine 11.

## Select Gluon and test a game
1. Restart Steam.
2. Install a free single-player DirectX 11 (or DirectX 12 if GPTK is imported) game.
3. Right-click the game → **Properties** → **Compatibility** → check **Force the use of a specific Steam Play compatibility tool** → select **Gluon** (default CodeWeavers base) or, if registered, **Gluon (Wine 11)** (upstream Wine 11). The choice is per game, so you can compare both on the same title (each game gets its own prefix per tool run; delete `compatdata/<appid>/pfx` when switching variants if the prefix misbehaves).
4. Press **Play** and verify the game window opens and renders.
5. To verify backend logs, set Launch Options to:
   `GLUON_D3D11=dxmt WINEDEBUG=+loaddll %command%`
