# Verified games

Games checked with Gluon so far, on one machine (Apple M5, macOS 27.2) through the native Steam client. Details and
diagnoses are in [STATUS.md](STATUS.md); benchmark method and caveats are in [PERFORMANCE.md](PERFORMANCE.md).

| Game | Steam app id | API | Backend | Status | Notes |
|---|---|---|---|---|---|
| Guacamelee! Super Turbo Championship Edition | 275390 | D3D9 (32-bit) | wined3d | Played through Steam | Steam overlay works with stable fps (user-verified, no artifacts) thanks to the overlay GL fix; ~120 fps vsync cap without the overlay |
| Captain Spirit | 845070 | D3D11 | DXMT | Played through Steam | About 60 fps average on the High preset (Steam overlay FPS counter, Apple M5); Steam overlay confirmed |
| Little Nightmares | 424840 | D3D11 | DXMT | Played through Steam | About 100–124 fps in the benchmark (menu scene, msync on) |
| The Witcher 3 (next-gen) | 292030 | D3D12 | D3DMetal (needs GPTK imported) | Runs from Steam | See below |
| Hogwarts Legacy | 990080 | D3D12 (UE4, Denuvo) | D3DMetal (needs GPTK imported) | Played through Steam: Steam Cloud save loaded, Steam overlay works; about 30–45 fps (Low preset, FSR 3 Quality) | See below |
| Mirror's Edge | 17410 | D3D9 (32-bit, UE3, SteamStub DRM) | wined3d | Reaches the title screen through Steam | SteamStub validates Valve's `steamclient.dll`, which Wine loads as a native image with lsteamclient behind it ([ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)); it renders at 1280x720 in the top-left of the full screen; menu and gameplay not yet checked |
| BioShock | 7670 | D3D9 (32-bit, SteamStub DRM) | wined3d | Starts through Steam and plays its intro videos | Needs Valve's `Steam.dll` fetched by setup and placed at the Steam library root ([ADR 0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md)); menu, gameplay and the D3D10 mode not yet checked |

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
  - Requires the default **Gluon** variant; **Gluon (Wine 11)** cannot run D3DMetal.
- **Hogwarts Legacy (D3D12, UE4.27 + Denuvo):** two independent launch crashes were fixed. (1) The game reads
  `HKCU\Software\Valve\Steam\SteamPath` and dereferences NULL when it is missing (page fault ~2 s after Play); the
  launcher now writes `SteamPath`/`SteamExe`/`InstallPath` into every prefix. (2) Like The Witcher 3, DXMT's `dxgi.dll`
  breaks GPTK's `D3D12CreateDevice`; the launcher detects D3D12 titles automatically (and has a 990080 quirk) and uses
  D3DMetal's dxgi. First start shows "Preparing Shaders..." for several minutes (CPU-bound, normal). The first launch
  through Steam (with the overlay shim active) may also sit on a black screen for a few minutes while D3DMetal compiles
  Metal pipelines (`MTLCompilerService` at ~800% CPU, no progress UI); wait for it. It is cached: the next launch went
  straight to the game. With the **Low** preset and **FSR 3 Quality** the user measured about **30–45 fps** (Steam
  overlay FPS counter, Apple M5). Requires the default **Gluon** variant.
- **Automatic D3D12 detection:** if the install contains a file or folder named `*dx12*` / `*d3d12*` (within 5 levels),
  or a UE `Config/*.ini` sets `DefaultGraphicsRHI_DX12`, the launcher sets `GLUON_D3D11=d3dmetal` (needs GPTK).
  Verified: Hogwarts Legacy and The Witcher 3 detected; Captain Spirit, Little Nightmares and Guacamelee not. An
  exported `GLUON_D3D11` wins; `GLUON_NO_QUIRKS=1` disables it.
- **Native macOS games with Gluon as the Steam Play default:** Tomb Raider (203160) downloaded its macOS build
  (`Tomb Raider.app`), ran natively and perfectly (user-verified), and no Gluon prefix was created. The global default
  only applies to Windows-only titles.
- "Verified" means it ran on one machine. Your results may differ.

## How to report a game

Open an issue or pull request with:

1. The game, Steam app id, and the graphics API it uses.
2. The tool variant (**Gluon** or **Gluon (Wine 11)**), your Mac model and macOS version, and whether GPTK was imported.
3. What works and what does not (start-up, rendering, input, saves, overlay), and any launch options you used.
4. The log `~/Library/Application Support/gluon/last-run.log`, ideally captured with
   `/usr/bin/env GLUON_LOG=1 %command%` as the launch option.
5. If you add a per-game fix, a quirk entry (`components/launcher/Sources/GluonKit/Environment/Quirks.swift`) with a
   one-line reason, as described in [ARCHITECTURE.md](ARCHITECTURE.md) and [CONTRIBUTING.md](../CONTRIBUTING.md).
