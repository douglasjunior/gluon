# Verified games

Games checked with Gluon so far, on one machine (Apple M5, macOS 27.2) through the native Steam client. Details and
diagnoses are in [STATUS.md](STATUS.md); benchmark method and caveats are in [PERFORMANCE.md](PERFORMANCE.md). Rows that
say "title screen", "menu" or "first screen" were checked without input: the frame rate is that screen's, and gameplay,
the Steam overlay and Steam Cloud were not exercised for them. A row names the Wine variant when it is not `cx`.

| Game | Steam app id | API | Backend | Status | Notes |
|---|---|---|---|---|---|
| Guacamelee! Super Turbo Championship Edition | 275390 | D3D9 (32-bit) | wined3d | Played through Steam | Steam overlay works with stable fps (user-verified, no artifacts) thanks to the overlay GL fix; ~120 fps vsync cap without the overlay |
| Captain Spirit | 845070 | D3D11 | DXMT | Played through Steam | About 60 fps average on the High preset (Steam overlay FPS counter, Apple M5); Steam overlay confirmed |
| Little Nightmares | 424840 | D3D11 | DXMT | Played through Steam | About 100–124 fps in the benchmark (menu scene, msync on) |
| The Witcher 3 (next-gen) | 292030 | D3D12 | D3DMetal (needs GPTK imported) | Runs from Steam | See below |
| Hogwarts Legacy | 990080 | D3D12 (UE4, Denuvo) | D3DMetal (needs GPTK imported) | Played through Steam: Steam Cloud save loaded, Steam overlay works; about 30–45 fps (Low preset, FSR 3 Quality) | See below |
| Brothers - A Tale of Two Sons | 225080 | D3D9 (32-bit, UE3; mixed-mode .NET executable) | wined3d | Plays through Steam: title, menu, new game, both brothers' keyboard controls, the Steam overlay in gameplay, clean audio | Needs Wine Mono ([ADR 0037](adr/0037-ship-wine-mono.md)) and SSE-built Wine PE code for crackle-free audio ([ADR 0044](adr/0044-build-wine-pe-code-with-sse-math.md)); about 54 fps on the title screen (wined3d `+fps`) and about 49 fps in the first level (Metal HUD on screen), Apple M5 |
| Sniper Elite 4 | 312660 | D3D11 and D3D12 (32-bit launcher, 64-bit game, Denuvo) | DXMT on `arm64` (quirk) | Played through Steam on `arm64`: launcher, PLAY, gameplay, Steam overlay | On `cx` the launcher opens (DXMT for the 32-bit process, [ADR 0042](adr/0042-gptk-routing-falls-back-to-dxmt-for-32-bit-processes.md)) and PLAY starts the game, which reaches Steam's API and exits under Rosetta 2: its DRM uses the x86 debug registers ([STATUS.md](STATUS.md#sniper-elite-4-exits-under-rosetta-2-x86-debug-registers)). Its news page needs Wine Gecko ([ADR 0043](adr/0043-ship-wine-gecko.md)) and its launcher-to-game handoff the bridge's wait ([ADR 0054](adr/0054-bridge-stays-until-every-game-process-exits.md)); fps not yet measured with the [PERFORMANCE.md](PERFORMANCE.md) method |
| Grand Theft Auto V Legacy | 271590 | D3D11, through the Rockstar Games Launcher (BattlEye) | DXMT on `arm64` | Story Mode played through Steam on `arm64` with the launch option `%command% -nobattleye`, which the quirk now adds itself (not validated through Steam since): launcher install and sign-in, menu about 64 fps, prologue 36–57 fps (about 49) at 1080p windowed | Needs the installer's heap tail flag, the launcher's pages from its child process ([ADR 0067](adr/0067-dxmt-swapchains-on-windows-of-another-process.md)), the game's window kept shown after GDI paints, the `-nobattleye` switch, and `SMCChecks` `none` for `GTA5.exe` (quirk, [ADR 0066](adr/0066-per-program-fex-options-from-quirks.md)); BattlEye cannot run (GTA Online is out); saves are Rockstar cloud saves, which the launcher offers to turn on, and whose settings are reachable from Home (Other programs, not yet validated through Steam); free roam not yet checked; fullscreen goes black, so the game's tip says to keep it windowed; see STATUS, "GTA V on the `arm64` variant" |
| DmC Devil May Cry | 220440 | D3D9 (32-bit, UE3) | wined3d | Reaches the title screen through Steam | About 210 fps on the title screen in 1080p fullscreen (wined3d `+fps`, Apple M5); gameplay not yet checked |
| Ori and the Blind Forest: Definitive Edition | 387290 | D3D11 (32-bit, Unity) | DXMT | Reaches the title screen through Steam | 120 fps on the title screen (vsync cap, Metal HUD); gameplay not yet checked |
| RiME | 493200 | D3D11 (UE4) | DXMT | Reaches the main menu through Steam | About 22 fps in the menu scene at 1080p with default settings, GPU-bound (about 48 ms GPU per frame, Metal HUD); gameplay not yet checked |
| Batman: Arkham Origins | 209000 | D3D11 (32-bit, UE3) | DXMT | Plays through Steam (Single-Player launch option): title screen and gameplay | About 28 fps on the title screen at its default 1280x720 (Metal HUD on screen); no one-second freezes with DXMT placed memory in own pages ([ADR 0047](adr/0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md)) |
| Crash Bandicoot N. Sane Trilogy | 731490 | D3D11 | DXMT | Played through Steam: menu, intro, hub and first level ([game drive](adr/0053-game-drive-s-like-proton.md)) | 60 fps (the game's cap, about 7 ms GPU, Metal HUD) in 1080p windowed; it quits only through its own menu |
| Spyro Reignited Trilogy | 996580 | D3D11 (UE4, Denuvo) | DXMT | Reaches the main menu through Steam | About 76 fps in the menu at 1080p (Metal HUD, Apple M5); gameplay not yet checked |
| Mafia II: Definitive Edition | 1030830 | D3D11 | DXMT | Reaches the title screen through Steam (the game executable launch option, not the 2K launcher) | About 120 fps on the title screen at 1080p (Metal HUD, Apple M5); gameplay not yet checked |
| LEGO Star Wars: The Skywalker Saga | 920210 | D3D11 (Denuvo) | DXMT | Reaches its first screen (epilepsy warning) through Steam | 60 fps there (its cap, about 3 ms GPU, Metal HUD) at 1080p; menus and gameplay not yet checked |
| God of War | 1593500 | D3D11 | DXMT | Reaches the 3D main menu through Steam | About 27 fps in the menu scene at 1080p with default settings, GPU-bound (about 60 ms GPU per frame, Metal HUD); gameplay not yet checked |
| Sniper Elite 5 | 1029690 | D3D12, through a 64-bit launcher | D3DMetal (routing per [ADR 0042](adr/0042-gptk-routing-falls-back-to-dxmt-for-32-bit-processes.md)) | Played through Steam: first-time setup, main menu (about 80 fps), new campaign reaches gameplay at about 50–56 fps (GPU 12–14 ms, 1470x956, Apple M5); Steam Cloud synced; clean exit through Quit to Desktop | Launch option 1. The launcher's embedded news page needs Wine Gecko ([ADR 0043](adr/0043-ship-wine-gecko.md)). Steam's API loads through the bridge ([ADR 0054](adr/0054-bridge-stays-until-every-game-process-exits.md)). PLAY offers Easy Anti-Cheat, which was declined (online multiplayer only, not used). Mouse turns the camera; keyboard movement in gameplay and audio were not verified |
| Strange Brigade | 312670 | D3D12 and Vulkan, through a 64-bit HTML launcher | — | Blocked: the launcher window stays white | See STATUS, "Known issues"; the D3D12 and Vulkan executables were not reached |
| Marvel's Spider-Man Remastered | 1817070 | D3D12 | — | Blocked: exits about 2 s after start | See STATUS, "Known issues" |
| Trine 4: The Nightmare Prince | 690640 | D3D11 | DXMT | Reaches the title screen through Steam | About 66 fps there at 1080p (Metal HUD, Apple M5); gameplay not yet checked |
| Call of Juarez: Gunslinger | 204450 | D3D11 | — | Blocked: aborts about 5 s after start | Needs a media backend for Windows Media video; see STATUS, "Known issues" |
| Darksiders Warmastered Edition | 462780 | Vulkan | — | Blocked: cannot create a Vulkan instance | Vulkan-only renderer; no Vulkan driver is staged (see STATUS) |
| Mirror's Edge | 17410 | D3D9 (32-bit, UE3, SteamStub DRM) | wined3d | Played through Steam: title, menu, new game, intro movie, first level (tutorial), Steam overlay with its FPS counter, fullscreen scaled to the Retina display, clean exit | SteamStub validates Valve's `steamclient.dll`, which Wine loads as a native image with lsteamclient behind it ([ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)); about 30 fps median in the first level (wined3d `+fps`, 62 fps in menus), about 17 fps at 1440x900 with high settings, Apple M5; the 3D scene renders white at the native 1470x956 (STATUS, "Known issues"); audio and Steam Cloud not checked |
| BioShock | 7670 | D3D9 and D3D10 (32-bit, SteamStub DRM) | wined3d (D3D9), DXMT (D3D10) | Played through Steam in D3D10 (DXMT, the default) and in D3D9 (the per-game lower DirectX option, [ADR 0048](adr/0048-directx-fallback-for-multi-api-games.md)): both reach the level and pass the water-surface scene; D3D10 shows no one-second freezes in the menu or in gameplay ([ADR 0047](adr/0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md)) | Needs Valve's `Steam.dll` fetched by setup and placed at the Steam library root ([ADR 0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md)); D3D10 needs the shader compiler patches and the DXMT patches (see STATUS). Known issues: a manual save in D3D10 takes a long time (D3D9 not tested), and sound effects crackle lightly in both; long play sessions and Steam Cloud not validated |
| Just Cause 2 | 8190 | D3D10 (32-bit, Steam CEG DRM) | DXMT | Played through Steam: title, menu, new game, intro cutscene, first mission (skydive) with keyboard, HUD, Steam overlay, autosave, Steam Cloud upload, clean exit | About 41 fps in the menu and 58–60 fps in the cutscene and gameplay (Metal HUD, Apple M5); audio not checked by ear. Starts in fullscreen at any saved resolution on `arm64` ([0059](adr/0059-dxmt-surface-follows-the-window-on-arm64.md)). Needs Valve's `SteamService.exe` fetched by setup, which Steam runs for its CEG steps on the first launch ([ADR 0055](adr/0055-run-steams-ceg-steps-like-steam-for-linux.md)) |
| Sniper Elite V2 | 63380 | D3D9/D3D11 (32-bit, Steam CEG DRM), through an HTML launcher | — | Blocked: the launcher window never shows | Steam's CEG processing works through Steam (the executable is written on the first launch, [ADR 0055](adr/0055-run-steams-ceg-steps-like-steam-for-linux.md)); the launcher needs Wine Gecko ([ADR 0043](adr/0043-ship-wine-gecko.md)), and was not run again with it; the game was not reached |
| Grand Theft Auto: San Andreas | 12120 | D3D9 (32-bit, no Steamworks) | wined3d | Played through Steam: intro movies, menu, new game, gameplay with keyboard and mouse, clean audio and video (user-verified), Steam overlay opens, clean exit | Needs FreeType and fonts ([ADR 0038](adr/0038-ship-freetype-and-wine-fonts.md)), emulated display modes ([ADR 0045](adr/0045-emulate-display-mode-changes.md)), the GStreamer media backend ([ADR 0046](adr/0046-ship-gstreamer-media-backend.md)) and the overlay loaded in the game process ([ADR 0051](adr/0051-load-the-overlay-in-the-game-process.md)); median about 85 fps in gameplay with the game's frame limiter off, higher resolution and anti-aliasing (wined3d `+fps`, Apple M5); no Steam Cloud (saves stay in the prefix's `Documents`); game input while the overlay is open not checked |
| Gotham Knights | 1496790 | D3D12 (UE4) | D3DMetal (needs GPTK imported) | Played through Steam with this build: main menu (about 60 fps), intro video, character select, first area in gameplay at about 52–60 fps (GPU 10–14 ms, 1470x956, Apple M5); keyboard movement, Steam overlay, Steam Cloud upload and a clean exit through Quit to Desktop | A per-game quirk selects D3DMetal: the game is D3D12-only and nothing in its install shows it. Audio not checked by ear |
| Deep Rock Galactic | 548430 | D3D11 and D3D12 (UE4; picked by launch option) | DXMT (D3D11), D3DMetal (D3D12, needs GPTK imported) | Played through Steam in both: title, drop pod (tutorial) with mouse camera, Steam overlay, Steam Cloud, clean exit through the menu | D3D11 (default and `-dx11` options): title about 120 fps, drop pod 66–104 fps. D3D12 (`-dx12` option, detected from the argument, [ADR 0041](adr/0041-d3d12-from-the-game-command-line.md)): title about 116 fps, drop pod about 93 fps; Apple M5, 1470x956, Metal HUD. Audio and a controller not checked |

## Notes

- Benchmark numbers for the D3D9/D3D11 titles come from menu scenes and mostly single runs, so treat them as indicative,
  not as gameplay performance.
- **The Witcher 3 (next-gen, D3D12):**
  - Use **borderless**, not exclusive fullscreen. Exclusive fullscreen (`FullScreenMode=2` in `dx12user.settings`) loses
    keyboard focus under winemac; borderless (`FullScreenMode=1`) works.
  - A per-game quirk skips the REDlauncher (`redprelauncher.exe` / `redlauncher.exe`), which crashes under Wine, and
    runs `bin/x64_dx12/witcher3.exe` directly. It also sets `GLUON_D3D11=d3dmetal`, because DXMT's `dxgi.dll` breaks
    `D3D12CreateDevice`. Disable quirks with the launch option `/usr/bin/env GLUON_NO_QUIRKS=1 %command%`.
  - Steam overlay (Shift+Tab, FPS counter) and Steam Cloud saves were verified on this title in both directions (751
    saves downloaded; a new in-game save uploaded with `Upload complete, result OK`); gameplay was reached.
  - Performance is the weak spot: with the auto-detected settings (FSR Auto, ray tracing on) early gameplay ran at about
    10–30 fps (14.4 fps average in one bench sample). With the **Low** preset at **1080p**, **FSR Quality**, ray tracing
    off and no frame generation, the user measured about **45 fps** on average in an in-game scene (Steam overlay FPS
    counter, Apple M5).
  - Requires the `cx` runtime; `arm64` cannot run D3DMetal.
- **Hogwarts Legacy (D3D12, UE4.27 + Denuvo):** two independent launch crashes were fixed. (1) The game reads
  `HKCU\Software\Valve\Steam\SteamPath` and dereferences NULL when it is missing (page fault ~2 s after Play); the
  launcher now writes `SteamPath`/`SteamExe`/`InstallPath` into every prefix. (2) Like The Witcher 3, DXMT's `dxgi.dll`
  breaks GPTK's `D3D12CreateDevice`; the launcher detects D3D12 titles automatically (and has a 990080 quirk) and uses
  D3DMetal's dxgi. First start shows "Preparing Shaders..." for several minutes (CPU-bound, normal). The first launch
  through Steam (with the overlay shim active) may also sit on a black screen for a few minutes while D3DMetal compiles
  Metal pipelines (`MTLCompilerService` at ~800% CPU, no progress UI); wait for it. It is cached: the next launch went
  straight to the game. With the **Low** preset and **FSR 3 Quality** the user measured about **30–45 fps** (Steam
  overlay FPS counter, Apple M5). Requires the default **Gluon** variant.
- **Automatic D3D12 detection:** the launcher (`D3D12Routing`) sets `GLUON_D3D11=d3dmetal` (needs GPTK) for a game
  whose launch arguments or install files say D3D12; the rules and switches are in
  [CONFIGURATION.md](CONFIGURATION.md). By file names, verified: Hogwarts Legacy and The Witcher 3 detected; Captain Spirit, Little Nightmares and Guacamelee not. An
  exported `GLUON_D3D11` wins; `GLUON_NO_QUIRKS=1` disables it.
- **Native macOS games with Gluon as the Steam Play default:** Tomb Raider (203160) downloaded its macOS build
  (`Tomb Raider.app`), ran natively and perfectly (user-verified), and no Gluon prefix was created. The global default
  only applies to Windows-only titles.
- "Verified" means it ran on one machine. Your results may differ.

## How to report a game

Open an issue or pull request with:

1. The game, Steam app id, and the graphics API it uses.
2. The runtime the game ran on (`cx` or `arm64`), your Mac model and macOS version, and whether GPTK was imported.
3. What works and what does not (start-up, rendering, input, saves, overlay), and any launch options you used.
4. The log `~/Library/Application Support/gluon/last-run.log`, ideally captured with
   `/usr/bin/env GLUON_LOG=1 %command%` as the launch option.
5. If you add a per-game fix, a quirk entry (`components/launcher/Sources/GluonKit/Environment/Quirks.swift`) with a
   one-line reason, as described in [ARCHITECTURE.md](ARCHITECTURE.md) and [CONTRIBUTING.md](../CONTRIBUTING.md).
