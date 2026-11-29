# Testing Gluon in Steam (manual validation)

These steps modify files under your Steam directory and require your confirmation.
You can run the guided installer script or follow the manual steps below.

## Before you start: what each graphics API needs
- **DirectX 12 (high priority for most modern games):** import Apple's Game Porting Toolkit (D3DMetal).
  1. Run `./scripts/import-gptk.sh --open` (opens `https://developer.apple.com/download/all/?q=game`).
  2. Download the Game Porting Toolkit `.dmg` with your Apple ID.
  3. Run `./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg`.
- **DirectX 11:** uses **DXMT** (included in `dist/gluon/`, works out of the box).
- **DirectX 9 / 10 & Vulkan:** `wined3d` works out of the box for D3D9; DXVK / vkd3d-proton require
  KosmicKrisp + Wine Vulkan support (see [docs/STATUS.md](STATUS.md)).

## Option A — Guided installer (recommended)
1. Build and smoke-test Gluon:
   ```bash
   ./scripts/build.sh
   ./scripts/smoke.sh
   ```
2. Preview what the installer will do (no changes made):
   ```bash
   ./scripts/install-steam.sh --dry-run
   ```
3. Run the installer and confirm each prompt:
   ```bash
   ./scripts/install-steam.sh
   ```

## Option B — Manual installation
```bash
mkdir -p "$HOME/Library/Application Support/Steam/compatibilitytools.d"
ln -sfn "$PWD/dist/gluon" "$HOME/Library/Application Support/Steam/compatibilitytools.d/gluon"
```
Steam only lists compatibility tools for Windows games when Steam Play is enabled in the client by an
enabler dylib (`dist/gluon/lib/libgluon_enabler.dylib`, or an existing enabler in `Steam.app`).

## Select Gluon and test a game
1. Restart Steam.
2. Install a free single-player DirectX 11 (or DirectX 12 if GPTK is imported) game.
3. Right-click the game → **Properties** → **Compatibility** → check **Force the use of a specific Steam Play compatibility tool** → select **Gluon**.
4. Press **Play** and verify the game window opens and renders.
5. To verify backend logs, set Launch Options to:
   `GLUON_D3D11=dxmt WINEDEBUG=+loaddll %command%`
