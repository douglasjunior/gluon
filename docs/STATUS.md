# Status and roadmap

The current state of Gluon: what works, known issues, the backlog, open decisions and actions that need the user.
History lives in git; the reasons behind decisions live in [docs/adr](adr/README.md).

## Current state

Gluon ships as `Gluon.app` in a DMG, built by `scripts/package-app.sh` and attached to each GitHub Release by
`release.yml`, Developer ID signed and notarized when the signing secrets exist
([0023](adr/0023-developer-id-signed-and-notarized.md), [RELEASING.md](RELEASING.md)). The app is a SwiftUI setup wizard
in English and pt-BR with the runtime bundled ([0017](adr/0017-swiftui-setup-app-distributed-as-dmg.md)). It requires
macOS 15, the floor of DXMT's `winemetal.so` ([0035](adr/0035-steam-build-data-and-repository-checks.md)); only macOS
27.2 has been tested.

- **Wine:** CodeWeavers LGPL Wine 26.3.0 with msync ([0009](adr/0009-codeweavers-lgpl-wine-as-wine-base.md),
  [0010](adr/0010-msync-on-by-default.md)), with FreeType and Wine's own fonts so that Win32 dialogs have a size and
  text ([0038](adr/0038-ship-freetype-and-wine-fonts.md)).
- **.NET and HTML views:** Wine Mono is shipped as a shared install in `share/wine/mono/` (`10.4.1` for `cx` and
  `upstream`; `11.3.0` for `arm64`, [0037](adr/0037-ship-wine-mono.md)), and Wine Gecko `2.47.4` (32-bit and 64-bit) is
  shipped in `share/wine/gecko/` with `mshtml` enabled so embedded HTML launchers and managed/mixed-mode games start
  without an installer prompt.
- **Media:** GStreamer with an LGPL FFmpeg is shipped as the backend of Wine's `winegstreamer`, for movies played
  through DirectShow, Media Foundation or Windows Media (MPEG-1/2, WMV, VC-1, MPEG-4, H.264 video; MP2, MP3, WMA, AAC
  audio; ASF, MPEG program stream, AVI and MP4 containers). `smoke.sh`
  decodes an MPEG-1 and a WMV clip with it ([0046](adr/0046-ship-gstreamer-media-backend.md)).
- **Graphics:** DXMT for D3D10/11, D3DMetal from a user-imported GPTK for D3D12, wined3d for D3D9
  ([0006](adr/0006-graphics-backend-per-direct3d-api.md)).
- **Steam:** Gluon's own integration ([0025](adr/0025-own-steam-integration.md)): the enabler that makes the macOS Steam
  client offer Gluon ([0028](adr/0028-own-enabler.md)), `lsteamclient` with Gluon's patches
  ([0026](adr/0026-own-lsteamclient-patches.md)), and the overlay shim and OpenGL fix
  ([0027](adr/0027-own-overlay-shim.md)), loaded in the game's process by the overlay loader
  ([0051](adr/0051-load-the-overlay-in-the-game-process.md)). The enabler is validated on Steam build 1794536281; a new Steam build needs a
  new anchor file ([ANCHOR-MAINTENANCE.md](ANCHOR-MAINTENANCE.md)) and shows a notice in the app until it has one.
- **Launcher and setup:** native Swift, no Python ([0019](adr/0019-swift-only-launcher.md),
  [0022](adr/0022-setup-steps-native-in-swift.md)). The setup steps (fetch Valve's legacycompat files, register Gluon in
  Steam, the enabler, `config.vdf`, GPTK import) are shared by the app, "Open Steam" (try-out mode) and the
  `gluon-setup` CLI. `Steam.dll` for SteamStub games comes from Valve's CDN onto the user's Mac and into the root of
  the game's Steam library
  ([0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md)); Valve's `steamclient.dll` and `steamclient64.dll`
  come the same way into the prefix, where Wine loads them with `lsteamclient` running behind them
  ([0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)).
- **Lower DirectX path:** a game whose executable names more than one Direct3D generation gets a per-game option on
  Home to run on the lower one, and an offer after it closes early with an error
  ([0048](adr/0048-directx-fallback-for-multi-api-games.md),
  [CONFIGURATION.md](CONFIGURATION.md#lower-directx-for-a-game)).
  Validated through Steam on BioShock: detection saved `[9, 10]` for the game, and with `useLowerDirectX` on the game
  starts on its D3D9 path. Not validated: the offer dialog live from an installed Gluon.app, `open -g` reopening a
  running Gluon.app and bringing it to the front, and the early-exit threshold (to refine from measured start-up times
  of failing games) against real failing starts. Open: hiding `d3d11` or `d3d10core` may break a game that loads them
  for other work.
- **Optional:** a dev-only "Gluon (Wine 11)" variant (`dist/gluon-wine11`, not shipped): no msync, no D3DMetal; and
  an experimental "Gluon (FEX)" variant (`./scripts/build.sh --wine=arm64` -> `dist/gluon-arm64`, Steam tool
  `gluon_proton_fex`, not shipped in `Gluon.app`): upstream Wine 12.0-rc2 ARM64EC/WoW64 + FEX-darwin + DXMT, requiring
  Developer ID signing + provisioning profile (`APPLE_TEAM_ID`/`GLUON_SIGN_IDENTITY` and `GLUON_PROVISIONING_PROFILE`).

Verified through Steam on one machine (Apple M5, macOS 27.2): Guacamelee (D3D9), Captain Spirit and Little Nightmares
(D3D11), The Witcher 3 and Hogwarts Legacy (D3D12), with Steam Cloud and the Steam overlay; native macOS games (Tomb
Raider) stay native with Gluon as the Steam Play default. Details: [GAMES.md](GAMES.md).

`./scripts/smoke.sh` passes on that machine; the Vulkan items (DXVK, vkd3d-proton) are skipped because KosmicKrisp is
not staged, and D3D12 via D3DMetal is skipped unless GPTK is imported.

## Known issues

- **Releases up to 0.1.5 are ad hoc signed** and need Open Anyway on first launch. A signed release still needs the
  first-launch check from a browser-downloaded DMG on a clean account, including the App Management prompt the app needs
  to modify `Steam.app`.
- **Heavy D3D12 titles are slow.** The Witcher 3 reaches about 45 fps on Low at 1080p with FSR Quality; Hogwarts Legacy
  about 30 to 45 fps on Low with FSR 3, and its first launch compiles Metal pipelines for minutes on a black screen.
- **A title that uses both D3D11 and D3D12** cannot get DXMT and D3DMetal's `dxgi.dll` at the same time
  ([0012](adr/0012-per-game-quirks-and-automatic-d3d12-detection.md)).
- **Exclusive fullscreen loses keyboard focus under winemac** (seen in The Witcher 3); use borderless.
- **The overlay in a game without Steamworks is not validated yet** (ADR 0051): the overlay libraries load in the game's
  process, but no `GameOverlayActivated_t` reaches the shim there, so game input is probably not blocked while the
  overlay is open. A signal the shim can use without Steamworks is open.
- **The overlay shim costs about 7% FPS** on Little Nightmares (80 vs 86 fps), constant over time.
- **D3D9 over DXVK** is parked: DXVK on MoltenVK renders Guacamelee in grayscale
  ([0006](adr/0006-graphics-backend-per-direct3d-api.md)).
- **Steam Cloud uploads** rely on Steam following the symlinked path roots; verified on The Witcher 3, not documented by
  Valve ([0014](adr/0014-prefix-profile-layout-and-steam-registry-keys.md)).
- **Mirror's Edge renders its 3D scene white at the display's native size (1470x956):** menus and the HUD draw, the
  scene is white, fullscreen and windowed; 1280x720, 1440x900 and 1470x900 (windowed) render with the same effects. It
  is not MSAA or floating-point render targets (each turned off at 1470x956, still white). A standalone D3D9 sample with
  a back buffer the size of the screen and back-buffer reads does not reproduce it, and `+d3d9` traces of a white and a
  correct run show the same device, render target and depth-stencil creation, so the trigger may not be the resolution
  alone. Cause unknown; 1440x900 renders with every effect.
- **Fullscreen windows cover new top-level windows of other processes:** winemac puts the fullscreen window of the
  active application above everything of other applications, so a window another Wine process opens (an error box or
  launcher, Wine's crash dialog) stays behind it until the user switches with Cmd+Tab. Wine's crash dialog is therefore
  off by default and a crash leaves winedbg's backtrace in `last-run.log` ([0049](adr/0049-no-wine-crash-dialog.md)).
  The ordering itself is not fixed, and activating the new window's application was not validated.
- **Strange Brigade's launcher stays white:** its 64-bit HTML launcher (ieframe and jscript on Wine Gecko) loops on
  handled access violations inside Gecko's 64-bit `xul.dll` (+0xa31b17) while painting, with D3DMetal, DXMT or wined3d
  routing alike. Gecko's 32-bit and 64-bit document loading work (Sniper Elite 4 and 5 launchers, smoke items).
- **Marvel's Spider-Man Remastered exits at start:** `__fastfail` (`c0000409`) about 2 s after launch, inside its
  runtime-decrypted code and before any graphics DLL loads; the overlay shim and msync were ruled out.
- **Movies through Windows Media are untested in a game:** Grand Theft Auto: San Andreas plays its MPEG-1 intro movies
  through Steam ([GAMES.md](GAMES.md)); Call of Juarez: Gunslinger (Windows Media video) was not run again with the media
  backend. Containers and codecs outside the list in [0046](adr/0046-ship-gstreamer-media-backend.md) (Matroska,
  MPEG-TS, VP8/VP9, Ogg) are not shipped.
- **Vulkan-only games cannot start:** no Vulkan driver is staged (see the roadmap's free D3D12 path), so Darksiders
  Warmastered Edition fails at `vkCreateInstance`.
- **`GLUON_MSYNC=0` as a Steam launch option can be refused:** when Steam runs the game's install script first, that
  step's wineserver still runs with msync and the game process fails with `msync_init ... Server is running with
  WINEMSYNC but this process is not`. The Gluon.app setting (`msync` in `settings.json`) applies to both and works.
- **Rosetta 2** is only guaranteed through macOS 27 ([0005](adr/0005-rosetta-2-for-x86-translation.md)).

## Roadmap and backlog

- First-run validation of a signed release on a clean account (Gatekeeper, App Management prompt, GPTK import, both
  Steam modes, Restore Steam), then tag the next release.
- D3D12 and D3D11 performance work.
- **Free D3D12 path** (vkd3d-proton on KosmicKrisp). Assessment only: the KosmicKrisp tree
  (`procrastinine/maclauncher-kosmickrisp` `01afe442`) is a Mesa build driven by a `.mjs` recipe that needs `node`,
  `mako`, `pyyaml`, `glslangValidator`, an x86_64 `libLLVM` and the Vulkan loader; Wine must be reconfigured with an
  x86_64 Vulkan loader, and vkd3d-proton 3.1 needs Vulkan 1.3 features KosmicKrisp must expose.
- **DXVK for D3D9** on MoltenVK or KosmicKrisp, to replace OpenGL. The prototype passes the offscreen smoke test but
  renders grayscale; ideas: a D3D9 colour-readback test, shader dumps, DXVK-Sarek's `d3d9.splitSamplerSlots`.
- **Native arm64 + FEX-Emu** (Rosetta-free): experimental `--wine=arm64` (`dist/gluon-arm64`, tool
  `gluon_proton_fex`) runs Wine 12.0-rc2 ARM64EC/WoW64 + FEX-darwin + DXMT and has been verified live through Steam on
  Sniper Elite 4 (32-bit HTML launcher -> 64-bit DX11 game -> HD gameplay at 30–40 fps with interactive Steam Overlay);
  still experimental, lacks D3DMetal and KosmicKrisp, and is not shipped in `Gluon.app`.
- Retina and `DXMT_METALFX_SPATIAL_SWAPCHAIN` A/B, and FPS runs with the display awake
  ([PERFORMANCE.md](PERFORMANCE.md)).

## Open decisions

- Whether to ship the "Gluon (Wine 11)" variant in the app (today dev-only).

## Diagnoses worth keeping

### The Witcher 3 start-up crash (prefix layout bisect)

Symptom: about two of three starts died (`Unhandled page fault ... at 00000001428104B0`, engine allocator) or froze on
the first screen (all threads suspended by the game's crash handler). A prefix copy was bisected with the game run
directly with Steam's environment and `GLUON_NO_QUIRKS=1` (OK = window presenting frames; CPU alone is not a valid
check, a spinning crash handler burns about 100%):

| `drive_c/users` layout | Result |
|---|---|
| Original (`crossover` real, `douglas` real) | OK x4 (+1 earlier) |
| `steamuser` real, `crossover`/`douglas` link to it | hang, spin, hang, spin |
| Real Documents/AppData plus legacy dirs on top | hang, crash |
| Legacy links merged (previous launcher) | hang (0 presents, 32 threads in `wait_suspend`) |
| Inverted: `crossover` real, `steamuser`/`douglas` link to it | OK x5 |

Conclusion: the first breaking change was making Wine's own profile a symlink. Fixed by the inverted layout
([0014](adr/0014-prefix-profile-layout-and-steam-registry-keys.md)). msync, the Steam overlay and the migrated saves
were ruled out in an 18-run matrix.

### D3D12 on The Witcher 3 and Hogwarts Legacy (DLL mix)

The `Unhandled page fault on execute access to 0020019008070C10` was not NVIDIA Streamline or nvapi. With the default
`GLUON_D3D11=dxmt` the prefix gets DXMT's `dxgi.dll`, while GPTK's `d3d12.dll` expects D3DMetal's own `dxgi.dll`, so a
unix dispatch pointer is NULL. A ten-line `D3D12CreateDevice` test crashes identically unless `GLUON_D3D11=d3dmetal`.
Fix: [0012](adr/0012-per-game-quirks-and-automatic-d3d12-detection.md). Deep Rock Galactic's `-dx12` launch option
crashed the same way ([0041](adr/0041-d3d12-from-the-game-command-line.md)).

### Hogwarts Legacy launch crash

Two independent causes. (1) The game reads `HKCU\Software\Valve\Steam\SteamPath` and dereferences NULL when it is absent
(page fault about two seconds after Play); fixed by writing `SteamPath`/`SteamExe`/`InstallPath`. (2) The DXMT/D3DMetal
`dxgi` clash above. Denuvo itself works under Wine here.

### Steam overlay FPS decay on OpenGL titles

Valve's overlay streams its vertex data with thousands of tiny `glBufferSubData` calls per frame; on Apple's
Metal-backed OpenGL each one forces a command-buffer submit. Fixed by the OpenGL fix in
[0027](adr/0027-own-overlay-shim.md). Minimize/restore, App Nap, msync and wined3d `csmt` were tested and are not the
cause.

### Steam CEG on macOS (Just Cause 2)

CEG games kept the holes in their executable because macOS Steam leaves out the steps Steam for Linux runs for a
compatibility tool; the enabler runs them with Valve's `steamservice.exe` and a Wine patch keeps the service module
under Steam's timeout ([0055](adr/0055-run-steams-ceg-steps-like-steam-for-linux.md), measurements in
[STEAM-INTEGRATION-SPEC.md](STEAM-INTEGRATION-SPEC.md#ceg-custom-executable-generation), results in
[GAMES.md](GAMES.md)).

### SteamStub games (BioShock): "Application load error (0x02)"

BioShock (app 7670, 32-bit, `.bind` section) exits before it loads any Steam client DLL. The trace
(`WINEDEBUG=+file,+reg,+loaddll`) shows it opening `Steam.dll` in its own folder and every parent up to `Z:\`, never
reading the registry. macOS Steam has no `legacycompat` files, so Gluon fetches Valve's from Valve's CDN and the
launcher places `Steam.dll` at the root of the game's Steam library, an ancestor of the game folder
([0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md)). Validated on BioShock: the file inside the
prefix, as Proton has it, did not help, and the same file in a folder above the game (or next to the exe) lets the
game start.

### Denuvo v4 on Apple Silicon (Sniper Elite 4)

Symptom: Sniper Elite 4 (`312660`) opens its 32-bit launcher, initializes Steamworks, and exits quietly after about 8 s
from `SniperElite4_DX11.exe` with `ExitProcess(0x8850000A)` under Rosetta 2 (`cx` and `upstream` variants alike), making
no network connection and before creating a window or D3D device.

Root cause & verified `arm64 + FEX` fixes (`dist/gluon-arm64`, verified through Steam from launcher PLAY to HD gameplay
at 30–40 fps and interactive `Shift+Tab` Steam Overlay):

1. **Hardware debug registers (`Dr0`–`Dr7`, `EFLAGS.RF`):** Denuvo v4 checks x86 debug registers and hardware execute
   breakpoints; Rosetta 2 does not emulate them. Implemented `CONTEXT_DEBUG_REGISTERS`, hardware execute breakpoints,
   `Dr6` status bits, and `EFLAGS.RF` single-instruction resume in FEX-darwin + Wine 12 ARM64EC
   (`patches/fex/0001-arm64ec-debug-registers.patch`, `patches/wine-arm64/0003-ntdll-arm64ec-debug-registers.patch`).
2. **`llvm-mingw` & 32-bit delay-imports:** Building `arm64` Wine with `--with-mingw=llvm-mingw` avoids Apple Clang's
   broken varargs exit thunks that crashed TLS/schannel in `secur32.dll`; putting `llvm-mingw`'s `*-w64-mingw32-*`
   symlinks ahead of `/opt/homebrew/bin` prevents GNU `i686-w64-mingw32-dlltool` from dropping `-delayload` on 32-bit
   DLLs (`ucrtbase.dll` circular init with `user32`/`advapi32`/`mpr.dll`).
3. **`RtlIsEcCode` bounds & EFLAGS preservation:** Fixed out-of-range recursion in `RtlIsEcCode`
   (`patches/wine-arm64/0004-ntdll-arm64ec-rtliseccode-bounds.patch`) and set `LMISXH_AKMOCL_EFLAGS=0` for `arm64` in
   `Tuning.swift` so FEX-darwin preserves its emulated flags across `SyncThreadContext`.
4. **Launcher -> game Steam handoff:** `gluon_bridge.exe` calls `ProcessWineMakeProcessSystem` (same strategy as
   Proton's `steam_helper/steam.c`) so `HKCU\Software\Valve\Steam\ActiveProcess\pid` stays alive after the 32-bit
   launcher exits and `SniperElite4_DX11.exe` initializes Steamworks.
5. **Steam Overlay & Steam tool registration on Wine 12:** Added `com.apple.security.cs.allow-dyld-environment-variables`
   and `disable-executable-page-protection` to `wine_arm64_entitlements.plist`
   (`patches/wine-arm64/0001-loader-gluon-bundle-id-and-entitlements.patch`), `__CX_UNIX_` PE-to-Unix env promotion in
   `dlls/ntdll/unix/process.c` (`patches/wine-arm64/0005-ntdll-unix-env-promotion.patch`), `Wine Mono 11.3.0 arm64` +
   `Wine Gecko 2.47.4` with `mshtml` enabled, and Steam tool ID `gluon_proton_fex` (Steam drops `_arm64` tool IDs).

## User actions

Pending actions that need the user, because they touch the host or `Steam.app`:

- **Enable Steam Play in `Steam.app` from a source build:** quit Steam (Cmd+Q), then run `./scripts/install-steam.sh` in
  your own Terminal (macOS App Management blocks background agents from modifying `/Applications/Steam.app`). Undo with
  `./scripts/install-steam.sh --uninstall-enabler`. With `Gluon.app` this is the "Install into Steam" button.
- **Optional "Gluon (Wine 11)" in the Steam picker:** `./scripts/build.sh --wine=upstream`, then
  `./scripts/install-steam.sh --with-wine11 --skip-gptk` (undo with `--uninstall-wine11`).
- **SteamStub and CEG games (BioShock, Mirror's Edge, Just Cause 2):** run `./scripts/fetch-legacycompat.sh` in your
  own Terminal (it writes only `~/Library/Application Support/gluon/legacycompat`; `--dry-run` shows the download
  first), then start the game through Steam; the launcher puts `Steam.dll` in your Steam library root (listed in
  `~/Library/Application Support/gluon/legacycompat-placements.txt`, removed again by Uninstall Gluon) and Valve's
  steamclient DLLs in the game's prefix. For a CEG game Steam runs the fetched `SteamService.exe` during the launch.
- **DirectX 12 games:** import Apple's GPTK with `Gluon.app` or `./scripts/import-gptk.sh`.
- **Steam integration checks that cannot be automated here:** behavior across a real Steam client update, the macOS App
  Management prompt on a clean user account, and clicking Steam's Stop button in its UI.
- **macOS 15 and 26:** Gluon has only run on macOS 27.2; a run on an older supported macOS is still needed.
- **Host tools for the free D3D12 and DXVK work** (`node`, `mako`, `pyyaml`, `glslang`, an x86_64 Vulkan loader) are not
  installed; agents must ask before installing anything.
