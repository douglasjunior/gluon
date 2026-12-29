# Status and roadmap

The current state of Gluon: what works, known issues, the backlog, open decisions and actions that need the user.
History lives in git; the reasons behind decisions live in [docs/adr](adr/README.md).

## Current state

Gluon ships as `Gluon.app` in a DMG, built by `scripts/package-app.sh` and attached to each GitHub Release by
`release.yml`, Developer ID signed and notarized when the signing secrets exist
([0023](adr/0023-developer-id-signed-and-notarized.md), [RELEASING.md](RELEASING.md)). The app is a SwiftUI setup wizard
in English and pt-BR. It embeds no runtime: setup downloads the Wine variant the user picks as default, and the app
downloads another when a game is switched to it ([0057](adr/0057-downloaded-runtimes-and-per-game-variant.md)). It
requires macOS 15 ([0035](adr/0035-steam-build-data-and-repository-checks.md)), the deployment target Gluon builds all
its native code for, DXMT's `winemetal.so` included (`MIN_MACOS` in `components/native.mk`); Gluon's own tests ran only
on macOS 27.2.

- **Wine:** CodeWeavers LGPL Wine 26.3.0 with msync ([0009](adr/0009-codeweavers-lgpl-wine-as-wine-base.md),
  [0010](adr/0010-msync-on-by-default.md)).
- **Wine variants:** `cx` (Rosetta 2, D3DMetal for D3D12) and `arm64` (FEX, no D3D12 backend yet, macOS 26 or later),
  chosen per game in Gluon.app ([ARCHITECTURE.md](ARCHITECTURE.md#tool-and-runtimes),
  [0056](adr/0056-native-arm64-variant-with-fex.md)).
- **Runtime contents:** Wine Mono ([0037](adr/0037-ship-wine-mono.md)), Wine Gecko
  ([0043](adr/0043-ship-wine-gecko.md)), FreeType and fonts ([0038](adr/0038-ship-freetype-and-wine-fonts.md)) and a
  GStreamer media backend; its codecs and containers are listed in [0046](adr/0046-ship-gstreamer-media-backend.md).
- **Graphics:** DXMT for D3D10/11, D3DMetal from a user-imported GPTK for D3D12, wined3d for D3D9
  ([ARCHITECTURE.md](ARCHITECTURE.md#graphics-backends)).
- **Steam:** Gluon's own integration ([0025](adr/0025-own-steam-integration.md)): enabler, `lsteamclient` patches,
  overlay shim, GL fix and overlay loader ([ARCHITECTURE.md](ARCHITECTURE.md#components-reused-vs-rewritten)). The
  enabler tries one reference anchor file on whatever `steamclient.dylib` runs
  ([0075](adr/0075-try-the-newest-tested-steam-build-on-any-steam.md)): build 1798075442, checked by `anchor_probe`
  only, with the same `steamclient` UUID as 1797911173, the build used in Steam. Checked in try-out mode on build
  1797911173 with only a reference for 1797451042: every feature was `ok`, Portal reached its menu with the overlay,
  and one broken locator failed its own feature alone. A daily workflow opens a pull request or an issue for a new
  stable or beta build ([0076](adr/0076-check-new-steam-builds-daily.md),
  [anchor-maintenance.md](../.agents/skills/steam-enabler/references/anchor-maintenance.md#automatic-check)).
- **Launcher and setup:** native Swift, no Python ([0019](adr/0019-swift-only-launcher.md),
  [0022](adr/0022-setup-steps-native-in-swift.md)). The setup steps (fetch Valve's [legacycompat
  files](ARCHITECTURE.md#valves-legacycompat-files), register Gluon in Steam, the enabler, `config.vdf`, GPTK import)
  are shared by the app, "Open Steam" (try-out mode) and the `gluon-setup` CLI.
- **Updating Gluon:** replacing `Gluon.app` leaves the tool, anchors and enabler of the previous version. Home says
  so and offers to set up again, which resets Gluon's settings and per-game choices; nothing is migrated
  ([0077](adr/0077-an-update-sets-up-again.md)). Checked from the app over a 0.3.4 enabler in the
  installed Steam (build 1797911173): every feature reports ok and Portal runs with Steam opened from its icon. When
  macOS refuses the change without App Management, `Steam.app` stays as it was. Not validated in try-out mode.
- **Lower DirectX path:** a game whose executable names more than one Direct3D generation gets a per-game option on Home
  to run on the lower one, and an offer after it closes early with an error
  ([0048](adr/0048-directx-fallback-for-multi-api-games.md),
  [CONFIGURATION.md](CONFIGURATION.md#lower-directx-for-a-game)). Validated through Steam on BioShock: detection saved
  `[9, 10]` for the game, and with `useLowerDirectX` on the game starts on its D3D9 path. Not validated: the offer
  dialog live from an installed Gluon.app, `open -g` reopening a running Gluon.app and bringing it to the front, and the
  early-exit threshold (to refine from measured start-up times of failing games) against real failing starts. Open:
  hiding `d3d11` or `d3d10core` may break a game that loads them for other work.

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
- **A title that uses both D3D11 and D3D12** cannot get DXMT and D3DMetal's `dxgi.dll` at once: a 32-bit launcher
  (Sniper Elite 4) gets DXMT, its 64-bit processes D3DMetal
  ([0012](adr/0012-per-game-quirks-and-automatic-d3d12-detection.md),
  [0042](adr/0042-gptk-routing-falls-back-to-dxmt-for-32-bit-processes.md)); smoke-tested with a stand-in toolkit
  folder, no real GPTK.
- **BioShock (7670) freezes for seconds on `arm64`** in D3D10 and can deadlock; cause unknown, parked; it runs on `cx`.
  In a 32-bit process on `arm64` an SRW lock waiter sometimes sleeps for good. Batman: Arkham Origins was not run on
  `arm64` ([investigation](../.agents/skills/game-compatibility/references/bioshock.md#freeze-and-deadlock-on-arm64)).
- **BioShock on `cx`:** a manual save in D3D10 takes a long time (but completes) and sound effects crackle lightly in
  D3D10 and D3D9; causes not proven. Long play, Steam Cloud and `tex2DOffset` shadow shaders are not validated ([open
  items](../.agents/skills/game-compatibility/references/bioshock.md#open-items)). The 32-bit DXMT stall is fixed
  ([0047](adr/0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md)).
- **Exclusive fullscreen loses keyboard focus under winemac** (seen in The Witcher 3); use borderless.
- **Games start without being the active macOS app** (`arm64`): accepted, one click fixes it
  ([detail](../.agents/skills/game-compatibility/references/diagnoses.md#games-start-without-being-the-active-macos-app-arm64)).
- **Just Cause 2 minimizes on losing focus and comes back grey** (`arm64`; `cx` not tested): open, not investigated
  ([detail](../.agents/skills/game-compatibility/references/diagnoses.md#dxmt-fullscreen-scaling-after-an-emulated-mode-change-arm64)).
- **Games whose Mac build is 32-bit only** are marked "unable to run 32-bit games" by Steam (a prohibited sign that
  stays); left on the default they run through Gluon with their Windows build
  ([0064](adr/0064-mac-builds-that-cannot-run-do-not-count-as-native.md)). Validated with Left 4 Dead 2; other cases
  [not tried](../.agents/skills/steam-enabler/references/steam-client.md#mac-builds-that-cannot-run).
- **The overlay in a game without Steamworks is not validated yet** (ADR 0051): the overlay libraries load in the game's
  process, but no `GameOverlayActivated_t` reaches the shim there, so game input is probably not blocked while the
  overlay is open. A signal the shim can use without Steamworks is open.
- **The overlay shim costs about 7% FPS** on Little Nightmares (80 vs 86 fps), constant over time.
- **D3D9 over DXVK** is parked: DXVK on MoltenVK renders Guacamelee in grayscale
  ([0006](adr/0006-graphics-backend-per-direct3d-api.md)).
- **Steam Cloud uploads** rely on Steam following the symlinked path roots; verified on The Witcher 3, not documented by
  Valve ([0014](adr/0014-prefix-profile-layout-and-steam-registry-keys.md)).
- **Mirror's Edge's 3D scene is white at the display's native size (1470x956):** cause unknown; use 1440x900
  ([detail](../.agents/skills/game-compatibility/references/diagnoses.md#mirrors-edge-white-3d-scene)).
- **Fullscreen windows cover new top-level windows of other processes** (error boxes, launchers) until Cmd+Tab; not
  fixed, and activating the new window's application was not validated. So Wine's crash dialog is off and the backtrace
  goes to `last-run.log` ([0049](adr/0049-no-wine-crash-dialog.md)).
- **Strange Brigade's launcher stays white** (a loop in Gecko's 64-bit `xul.dll`, with every backend)
  ([detail](../.agents/skills/game-compatibility/references/diagnoses.md#strange-brigade-white-launcher)).
- **Marvel's Spider-Man Remastered exits at start** (`__fastfail`); overlay shim and msync ruled out
  ([detail](../.agents/skills/game-compatibility/references/diagnoses.md#marvels-spider-man-remastered-exits-at-start)).
- **Sniper Elite 4 exits on `cx`:** its DRM needs x86 debug registers that Rosetta 2 does not emulate. Its quirk
  selects `arm64`, where it plays
  ([detail](../.agents/skills/game-compatibility/references/diagnoses.md#sniper-elite-4-exits-under-rosetta-2-x86-debug-registers)).
- **GTA V's picture goes black in fullscreen** (not diagnosed): keep it windowed. GTA Online is out, as BattlEye
  cannot run. Free roam, long play and `cx` are not validated
  ([detail](../.agents/skills/game-compatibility/references/gta-v.md#gta-v-on-the-arm64-variant)).
- **Grand Theft Auto IV's window stays black** on `arm64` after its launcher and sign-in work; not diagnosed
  ([detail](../.agents/skills/game-compatibility/references/gta-v.md#gta-v-on-the-arm64-variant)).
- **`select()` reports a socket in `exceptfds` when the peer ends its side**, on both variants; no game is known to fail
  from it; not fixed ([detail](../.agents/skills/game-compatibility/references/gta-v.md#gta-v-on-the-arm64-variant)).
- **UNBEATABLE opens and then exits with an error on loading** (M3 Pro, macOS 15.8.3; cause not known;
  [report](../.agents/skills/game-compatibility/references/diagnoses.md#a-failed-wine-boot-leaves-the-game-unable-to-start-issue-47)).
- **Movies through Windows Media are untested in a game** (Call of Juarez: Gunslinger was not run again with the media
  backend; GTA San Andreas plays MPEG-1). Containers and codecs outside [0046](adr/0046-ship-gstreamer-media-backend.md)
  (Matroska, MPEG-TS, VP8/VP9, Ogg) are not shipped.
- **Vulkan-only games cannot start:** no Vulkan driver is staged (see the roadmap's free D3D12 path), so Darksiders
  Warmastered Edition fails at `vkCreateInstance`.
- **`GLUON_MSYNC=0` as a Steam launch option can be refused:** when Steam runs the game's install script first, that
  step's wineserver still runs with msync and the game process fails with `msync_init ... Server is running with
  WINEMSYNC but this process is not`. The Gluon.app setting (`msync` in `settings.json`) applies to both and works.
- **One `arm64` `smoke.sh` run hung once:** a 32-bit `rundll32 setupapi,InstallHinfSection Wow64Install` in a new prefix
  stayed over an hour in the steamclient item, so the bridge kept waiting; the next two runs passed every item. Cause
  not found; it would also stall a game's first start.
- **Rosetta 2** is only guaranteed through macOS 27 ([0005](adr/0005-rosetta-2-for-x86-translation.md)).
- **In try-out mode a Steam self-update drops the enabler:** Steam restarts without it, so games do not show with Gluon
  until Steam is reopened from Gluon. Installed mode is not affected.
- **The crash-loop guard on an untested Steam build covers a crash at start only**, not one later than 300 seconds:
  there, open Steam without Gluon or set `GLUON_ENABLER_DISABLE`
  ([detail](../.agents/skills/steam-enabler/references/steam-client.md#crash-loop-on-an-untested-build)).
- **A new anchor file ships only with a Gluon release.** Planned: delivering it through the signed runtime catalog.
- **Some enabler values are still checked against numbers in the anchor file** instead of being read from the code: the
  `compat_webui` message plumbing, `terminate_fallback` and `ceg_servicecall`.
- **The D3D12 detector's scan cache** (`~/Library/Caches/gluon/d3d12/`) stores `""` for "nothing found" instead of an
  absent value.
- **After a failed first install, Restore Steam leads to Home** although setup is not complete.
- **Right clicks and control clicks on a Windows tray icon produce no event** in a `WINEDEBUG=+systray` trace on
  macOS 27 (the Rockstar Games Launcher's icon), so its context menu cannot be opened. Left clicks and double clicks
  arrive ([0068](adr/0068-derive-tray-icon-double-clicks-from-timing.md)). Cause not diagnosed.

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
- **`arm64` for every game:** a D3D12 backend (vkd3d-proton on a native Vulkan driver), the games of
  [GAMES.md](GAMES.md) tested on it, and FEX's cost measured against Rosetta 2, before it can become the default.
- **x86 debug registers through the ARM64EC context** (own PR): Wine and FEX exchange `Dr0`-`Dr7` and `EFLAGS.RF`
  through a private exception code today (`patches/wine-arm64/ntdll-arm64ec-debug-registers.patch`,
  `patches/fex/0003-arm64ec-debug-context.patch`), and `NtContinue` makes a round trip into FEX for every control
  context. The ARM64EC convention carries x64 registers inside the ARM64 context: FEX's `ARM64EC/Module.cpp` already
  maps `Dr0`-`Dr3` to `Bvr[0..3]`, `Dr6` to `Bcr[0]` and `Dr7` to `Bcr[1]`, disabled as incorrect. Confirm the mapping
  Windows uses (Microsoft's ARM64EC ABI), carry it in Wine's `context_x64_to_arm`/`context_arm_to_x64` and the Unix
  side, enable it in FEX, retest Sniper Elite 4, then offer the FEX part to FEX-Emu and the Wine integration to
  FEX-darwin.
- **Three links to a page that moved:** `patches/lsteamclient/README.md`, `components/overlay-loader/overlay_loader.h`
  and `components/overlay-shim/pipeline_variants.m` name `docs/STEAM-INTEGRATION-SPEC.md`, whose content is in the
  skills' `references/` ([0078](adr/0078-agent-references-live-in-skills.md)). They are inputs of the runtime hash, so
  correct them with the next change that publishes runtimes anyway, not alone.
- Retina and `DXMT_METALFX_SPATIAL_SWAPCHAIN` A/B, and FPS runs with the display awake
  ([PERFORMANCE.md](PERFORMANCE.md)).
- **Turn FEX's `preserve_all` back on** once an llvm-mingw release carries the Clang fix for
  [llvm-project#242966](https://github.com/llvm/llvm-project/issues/242966): drop
  `patches/fex/0004-mingw-no-preserve-all.patch` and check that the "x87 instructions keep callee-saved registers" smoke
  items still pass. Until then FEX spills every static register around its interpreter fallbacks, which costs some speed
  on x87-heavy code (not measured).

## Open decisions

- When `arm64` becomes the default variant at setup instead of a choice with no preselection.

## User actions

Pending actions that need the user, because they touch the host, `Steam.app` or the repository's settings:

- **Enable Steam Play in `Steam.app` from a source build:** build with `./scripts/build-tool.sh` and
  `./scripts/build.sh --variant=<variant>`, quit Steam (Cmd+Q), then run `./scripts/install-steam.sh` in your own
  Terminal (macOS App Management blocks background agents from modifying `/Applications/Steam.app`). Undo with
  `./scripts/gluon-setup.sh uninstall`. With `Gluon.app` this is the "Install into Steam" button.
- **SteamStub and CEG games (BioShock, Mirror's Edge, Just Cause 2):** run `./scripts/fetch-legacycompat.sh` in your
  own Terminal (it writes only `~/Library/Application Support/gluon/legacycompat`; `--dry-run` shows the download
  first), then start the game through Steam; the launcher puts `Steam.dll` in your Steam library root (listed in
  `~/Library/Application Support/gluon/legacycompat-placements.txt`, removed again by Uninstall Gluon) and Valve's
  steamclient DLLs in the game's prefix. For a CEG game Steam runs the fetched `SteamService.exe` during the launch.
- **DirectX 12 games:** import Apple's GPTK with `Gluon.app` or `./scripts/import-gptk.sh`.
- **Steam integration checks that cannot be automated here:** behavior across a real Steam client update, the macOS App
  Management prompt on a clean user account, and clicking Steam's Stop button in its UI.
- **macOS 15 and 26:** a user reported games opening on macOS 15.8.3 (issue 47); no test round of Gluon's own has run
  on a macOS older than 27.2, and nothing is known about macOS 26.
- **Host tools for the free D3D12 and DXVK work** (`node`, `mako`, `pyyaml`, `glslang`, an x86_64 Vulkan loader) are not
  installed; agents must ask before installing anything.
