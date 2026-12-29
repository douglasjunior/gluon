# Status and roadmap

The current state of Gluon: what works, known issues, the backlog, open decisions and actions that need the user.
History lives in git; the reasons behind decisions live in [docs/adr](adr/README.md).

## Current state

Gluon ships as `Gluon.app` in a DMG, built by `scripts/package-app.sh` and attached to each GitHub Release by
`release.yml`, Developer ID signed and notarized when the signing secrets exist
([0023](adr/0023-developer-id-signed-and-notarized.md), [RELEASING.md](RELEASING.md)). The app is a SwiftUI setup wizard
in English and pt-BR. It embeds no runtime: setup downloads the Wine variant the user picks as default, and the app
downloads another when a game is switched to it ([0057](adr/0057-downloaded-runtimes-and-per-game-variant.md)). It requires
macOS 15 ([0035](adr/0035-steam-build-data-and-repository-checks.md)), the deployment target Gluon builds all its
native code for, DXMT's `winemetal.so` included (`MIN_MACOS` in `components/native.mk`); Gluon's own tests
ran only on macOS 27.2.

- **Wine:** CodeWeavers LGPL Wine 26.3.0 with msync ([0009](adr/0009-codeweavers-lgpl-wine-as-wine-base.md),
  [0010](adr/0010-msync-on-by-default.md)), with FreeType and Wine's own fonts so that Win32 dialogs have a size and
  text ([0038](adr/0038-ship-freetype-and-wine-fonts.md)).
- **Wine variants:** `cx` (CodeWeavers' Wine under Rosetta 2, with D3DMetal for D3D12) and `arm64` (WineHQ ARM64EC
  with FEX, no Rosetta, no D3D12 backend yet, macOS 26 or later, [0056](adr/0056-native-arm64-variant-with-fex.md)). The variant is
  chosen per game in Gluon.app; Steam always runs the one "Gluon" tool
  ([0057](adr/0057-downloaded-runtimes-and-per-game-variant.md)).
- **Wine add-ons:** every runtime ships the Wine Mono release its Wine expects and Wine Gecko (32-bit and 64-bit) as
  shared installs in `share/wine/mono/` and `share/wine/gecko/` (versions in `sbom.cdx.json`), so managed and
  mixed-mode games and programs with an embedded HTML view start without a download ([0037](adr/0037-ship-wine-mono.md),
  [0043](adr/0043-ship-wine-gecko.md)). Neither `mscoree` nor `mshtml` is disabled.
- **Media:** GStreamer with an LGPL FFmpeg is shipped as the backend of Wine's `winegstreamer`, for movies played
  through DirectShow, Media Foundation or Windows Media (MPEG-1/2, WMV, VC-1, MPEG-4, H.264 video; MP2, MP3, WMA, AAC
  audio; ASF, MPEG program stream, AVI and MP4 containers). `smoke.sh`
  decodes an MPEG-1 and a WMV clip with it ([0046](adr/0046-ship-gstreamer-media-backend.md)).
- **Graphics:** DXMT for D3D10/11 (built from the pinned v0.81 source with `patches/dxmt/`), D3DMetal from a
  user-imported GPTK for D3D12, wined3d for D3D9 ([0006](adr/0006-graphics-backend-per-direct3d-api.md)).
- **Steam:** Gluon's own integration ([0025](adr/0025-own-steam-integration.md)): the enabler that makes the macOS Steam
  client offer Gluon ([0028](adr/0028-own-enabler.md)), `lsteamclient` with Gluon's patches
  ([0026](adr/0026-own-lsteamclient-patches.md)), and the overlay shim and OpenGL fix
  ([0027](adr/0027-own-overlay-shim.md)), loaded in the game's process by the overlay loader
  ([0051](adr/0051-load-the-overlay-in-the-game-process.md)). The enabler tries the anchor file of the
  newest tested Steam build (1797911173) on whatever `steamclient.dylib` runs
  ([0075](adr/0075-try-the-newest-tested-steam-build-on-any-steam.md)); the values that instructions show are read from
  the code ([0058](adr/0058-steam-build-identified-by-steamclient-uuid.md)). When something fails on a build it was not
  tested on, the app says Gluon needs to be updated. Checked in try-out mode on build 1797911173 with only a
  reference for 1797451042: every feature was `ok`, Portal reached its menu with the overlay, and one broken locator
  failed its own feature alone. A daily workflow checks the stable and beta clients Valve publishes and opens
  a pull request or an issue for a new build ([0076](adr/0076-check-new-steam-builds-daily.md),
  [anchor-maintenance.md](../.agents/skills/steam-enabler/references/anchor-maintenance.md#automatic-check)); it has never run on GitHub.
- **Launcher and setup:** native Swift, no Python ([0019](adr/0019-swift-only-launcher.md),
  [0022](adr/0022-setup-steps-native-in-swift.md)). The setup steps (fetch Valve's legacycompat files, register Gluon in
  Steam, the enabler, `config.vdf`, GPTK import) are shared by the app, "Open Steam" (try-out mode) and the
  `gluon-setup` CLI. `Steam.dll` for SteamStub games comes from Valve's CDN onto the user's Mac and into the root of
  the game's Steam library
  ([0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md)); Valve's `steamclient.dll` and `steamclient64.dll`
  come the same way into the prefix, where Wine loads them with `lsteamclient` running behind them
  ([0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)).
- **Updating Gluon:** replacing `Gluon.app` leaves the tool, anchors and enabler of the previous version. Home says
  so and offers to set up again, which resets Gluon's settings and per-game choices; nothing is migrated
  ([0077](adr/0077-an-update-sets-up-again.md)). Checked from the app over a 0.3.4 enabler in the
  installed Steam (build 1797911173): every feature reports ok and Portal runs with Steam opened from its icon. When
  macOS refuses the change without App Management, `Steam.app` stays as it was. Not validated in try-out mode.
- **Lower DirectX path:** a game whose executable names more than one Direct3D generation gets a per-game option on
  Home to run on the lower one, and an offer after it closes early with an error
  ([0048](adr/0048-directx-fallback-for-multi-api-games.md),
  [CONFIGURATION.md](CONFIGURATION.md#lower-directx-for-a-game)).
  Validated through Steam on BioShock: detection saved `[9, 10]` for the game, and with `useLowerDirectX` on the game
  starts on its D3D9 path. Not validated: the offer dialog live from an installed Gluon.app, `open -g` reopening a
  running Gluon.app and bringing it to the front, and the early-exit threshold (to refine from measured start-up times
  of failing games) against real failing starts. Open: hiding `d3d11` or `d3d10core` may break a game that loads them
  for other work.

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
  ([0012](adr/0012-per-game-quirks-and-automatic-d3d12-detection.md)). The 32-bit launcher of such a title (Sniper
  Elite 4) gets DXMT and its 64-bit processes D3DMetal
  ([0042](adr/0042-gptk-routing-falls-back-to-dxmt-for-32-bit-processes.md)); a smoke item covers the routing, with a
  stand-in toolkit folder and no real GPTK.
- **32-bit D3D10/11 games stall for about a second under stock DXMT on `cx`** (BioShock, Steam 7670: a freeze about
  once per second and black Bink videos; fine with `-dx9`). The tree carries the fix described in
  [0047](adr/0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md). On `cx` the smoke items "DXMT placed
  memory in a 32-bit process", "... after a module without NX_COMPAT loads late" and "DXMT argument buffer ring in a
  32-bit process" prove it; on `arm64` they pass with and without the fix, because the stall does not appear there.
  The items "DXMT small placed buffers share host pages in a 32-bit process", "DXMT placed memory of random sizes ..."
  and "DXMT places small buffers in a fragmented address space ..." check the allocator on both variants. The final code
  (DXMT v0.81, the slab allocator with its fallback, and the Wine patch) was validated through Steam on `cx` (Apple M5,
  macOS 27.2, Metal HUD on): BioShock in D3D10 holds a flat 60 fps in gameplay, the HUD shows DXMT v0.81, and there is
  no stall. Its audio crackles, a separate issue that was there before this change. Batman: Arkham Origins (Steam
  209000, D3D11) was run through Steam with the allocator before its last changes: it plays the intro videos, reaches the
  title screen at about 56 fps and gameplay at about 91 fps (1280x832), with a few slower frames while loading and no
  one-second freeze; it was not run again with the final code. On `arm64` BioShock in D3D10 still freezes for seconds
  when the player moves, with 7 to 12 threads spinning at 100% (most at DXMT's real-time worker priority), and can
  deadlock on a critical section (`RtlpWaitForCriticalSection ... blocked by`); this is not the placed-memory stall and
  its cause is not known. Lowering DXMT's worker priority did not change it. Wine reported no ID registers on macOS, so
  FEX emulated every x86 locked instruction with load/store exclusive loops; `ntdll-unix-macos-id-registers.patch`
  reports them ([0061](adr/0061-report-arm64-id-registers-on-macos.md)), which raised a contended 4-thread spin lock
  from 0.3M to 3.2M acquisitions/s, but BioShock through Steam with the patch (registers confirmed in its prefix)
  froze and deadlocked as before, and so did runs with `FEX_SMCCHECKS=none` and with `FEX_MULTIBLOCK=0`;
  hardware TSO keeps x86 store order across threads (a message-passing test saw no violation). FEX invalidating translated code
  when memory protections change ([FEX-Emu/FEX#6107](https://github.com/FEX-Emu/FEX/issues/6107)) is not the cause
  either: a counting build spent 0.2 s invalidating and 0.1 s waiting for it over a whole frozen session. The game suspends
  each of its threads once, right after creating it, and never during play, so a thread suspended while holding a FEX
  lock ([FEX-Emu/FEX#6216](https://github.com/FEX-Emu/FEX/issues/6216)) is not it. The deadlock is always the last two
  threads the game creates. A wake-up that never arrives may be the cause: in a 32-bit process on `arm64`, a thread
  waiting for an SRW lock sometimes sleeps for good although the lock is free. A 16-waiter condition variable sample
  left a waiter blocked in 4 of 40 runs with the ID register patch and 2 of 30 without it, and never on `cx` (20 runs),
  natively on arm64 or as x86-64 code (30 runs each). A copy of Wine's lock and wait-on-address code inside the sample
  shows the blocked thread was taken off the wait queue and sent its alert, and never woke. Handing an alert that comes
  for another wait back to the thread, in `RtlWaitOnAddress`, did not stop it. The smoke item "a condition variable
  wakes its waiters at the host's rate (32-bit)" reports such a waiter without failing. BioShock on
  `arm64` is parked with its cause unknown. Batman: Arkham Origins was not run on `arm64`.
- **BioShock (Steam 7670) runs in D3D10 and, with the lower DirectX option
  ([0048](adr/0048-directx-fallback-for-multi-api-games.md)), in D3D9:** both reach the level and pass the
  water-surface scene. Its D3D10 mode compiles plain HLSL at run time through `d3dx10_33`, and needs three groups of
  fixes, each with a smoke item:
  - Wine's shader compiler: `vkd3d-hlsl-sm4-half`, `vkd3d-hlsl-sample-cmp-offset`,
    `vkd3d-hlsl-unroll-one-loop-at-a-time`, `vkd3d-sv-clip-distance` and `d3dcompiler-d3d10-reflection` in
    `patches/wine-cx/`, plus `vkd3d-hlsl-sample-cmp-offset` in `patches/wine-arm64/` (the other four are already in
    Wine 12.0-rc2). Without them the game crashed with a NULL read after the intro videos, with every backend, or hung
    at the level load. Validated through Steam on `cx`: New Game loads the level in D3D10.
  - DXMT's placed memory (the item above).
  - DXMT draws without a vertex shader: `patches/dxmt/0002` drops them, as Direct3D does. Validated through Steam on
    `cx`: the water-surface scene no longer crashes in D3D10.

  Open, seen in Steam runs, cause not proven:
  - **A manual save in D3D10 takes a long time** but completes. The log shows repeated
    `RtlpWaitForCriticalSection ... wait timed out ... blocked by <thread>` while one game thread sits at about 99 %
    CPU; lock contention is suspected, not proven. A save in D3D9 was not tested.
  - **Sound effects crackle lightly** in D3D10 and D3D9 (music in the menu is fine). Ruled out: Wine's dsound math (an
    x87 build of dsound also crackles), 48 kHz resampling (it also crackles at 44.1 kHz) and CoreAudio underruns (no
    overload messages). The cause is unknown.
  - **Not validated:** long play sessions, Steam Cloud, shadow shaders that sample with `tex2DOffset` on a generic
    `sampler`, which still fail to compile (`E5005`, as in upstream), so shadows may be missing, and BioShock / Batman
    on `arm64`.
- **Exclusive fullscreen loses keyboard focus under winemac** (seen in The Witcher 3); use borderless.
- **Games start without being the active macOS app** (`arm64`, seen in every game tested): after Steam launches a game,
  `lsappinfo front` still reports Steam Helper and the macOS menu bar stays visible under the game's window. The game's
  Wine app becomes active when the user clicks in its window. Accepted: one click fixes it. A game that was never
  activated never gets the deactivation either, so it does not minimize on an app switch (Just Cause 2, below under
  "DXMT fullscreen scaling").
- **Games whose Mac build is 32-bit only** ([measured](../.agents/skills/steam-enabler/references/steam-client.md#mac-builds-that-cannot-run)): Steam
  marks them "unable to run 32-bit games" (a prohibited sign in the library, which stays). Left on the default they
  run through Gluon with their Windows build ([0064](adr/0064-mac-builds-that-cannot-run-do-not-count-as-native.md)),
  validated with Left 4 Dead 2. Not tried: a game whose Mac build is installed (Half-Life 2, Portal), which should
  download its Windows build first, and a native 64-bit Mac game left on the default, which should keep its Mac build.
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
- **One `arm64` `smoke.sh` run hung once:** a 32-bit `rundll32 setupapi,InstallHinfSection Wow64Install` in a new
  prefix stayed alive for over an hour during the steamclient item, so the bridge kept waiting; the next two runs passed
  every item. Cause not found; a hang there would also stall a game's first start.
- **Rosetta 2** is only guaranteed through macOS 27 ([0005](adr/0005-rosetta-2-for-x86-translation.md)).
- **In try-out mode a Steam self-update drops the enabler:** Steam restarts without it, so games do not show with Gluon
  until Steam is reopened from Gluon. Installed mode is not affected.
- **The crash-loop guard on an untested Steam build covers a crash at start only:** in Steam (build 1797911173, with a
  reference of another build) two real faults in `steam_osx` about 15 seconds after start left the record at 0, then 1,
  and on the third start every feature, `webpatch` included, was `failed` with the guard's reason and Steam stayed up.
  It does not cover a crash later than 300 seconds; there, open Steam without Gluon or set `GLUON_ENABLER_DISABLE`.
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
  `patches/fex/0003-arm64ec-debug-context.patch`), and `NtContinue` makes a round trip into FEX for every control context.
  The ARM64EC convention carries x64 registers inside the ARM64 context: FEX's `ARM64EC/Module.cpp` already maps
  `Dr0`-`Dr3` to `Bvr[0..3]`, `Dr6` to `Bcr[0]` and `Dr7` to `Bcr[1]`, disabled as incorrect. Confirm the mapping Windows
  uses (Microsoft's ARM64EC ABI), carry it in Wine's `context_x64_to_arm`/`context_arm_to_x64` and the Unix side, enable
  it in FEX, retest Sniper Elite 4, then offer the FEX part to FEX-Emu and the Wine integration to FEX-darwin.
- **Three links to a page that moved:** `patches/lsteamclient/README.md`, `components/overlay-loader/overlay_loader.h`
  and `components/overlay-shim/pipeline_variants.m` name `docs/STEAM-INTEGRATION-SPEC.md`, whose content is in the
  skills' `references/` ([0078](adr/0078-agent-references-live-in-skills.md)). They are inputs of the runtime hash, so
  correct them with the next change that publishes runtimes anyway, not alone.
- Retina and `DXMT_METALFX_SPATIAL_SWAPCHAIN` A/B, and FPS runs with the display awake
  ([PERFORMANCE.md](PERFORMANCE.md)).

- **Turn FEX's `preserve_all` back on** once an llvm-mingw release carries the Clang fix for
  [llvm-project#242966](https://github.com/llvm/llvm-project/issues/242966): drop `patches/fex/0004-mingw-no-preserve-all.patch`
  and check that the "x87 instructions keep callee-saved registers" smoke items still pass. Until then FEX spills every
  static register around its interpreter fallbacks, which costs some speed on x87-heavy code (not measured).

## Open decisions

- When `arm64` becomes the default variant at setup instead of a choice with no preselection.

## Diagnoses worth keeping

### A failed Wine boot leaves the game unable to start (issue 47)

With SIP disabled, Steam's inherited `DYLD_INSERT_LIBRARIES` can make dyld reject `steamloader.dylib` in the arm64e
`/usr/bin/arch` process. A failed `wineboot` could then leave Gluon to create `drive_c` and `dosdevices/s:`, which
made the next launch skip setup. Wine creates `drive_c` and its default drive links only when it creates `dosdevices`.
On macOS 27.2.1, the installed `cx` runtime's `wineboot -u` timed out at 45 seconds on separate copies of the incomplete
prefix with only `s:` and with `c:` added. Both runs wrote `.update-timestamp`. With both default links restored, boot
exited with status 0 in 8.7 seconds. On a fresh copy, `gluon run cmd /c ver` printed `Microsoft Windows 10.0.19045`
in 10.4 seconds on the first launch and 1.1 seconds on the second, with the boot marker retained.
With only `dosdevices/s:` and no `drive_c`, the same command recovered fresh scratch prefixes on both variants. It
printed the same Windows version in 9.6 seconds on `cx` and 7.9 seconds on `arm64`. Both prefixes had the boot marker,
the native `system32/kernel32.dll` and all three drive links.
A prefix whose first boot hung and was ended keeps `.update-timestamp`, and on `cx` `wineboot -u` then ends with status
53, because nothing is installed for it to run. Without that file it recovers, registry kept (28 s on `cx`, 24 s on
`arm64`, six boots at once).
Validated through Steam with DEVOUR (Unity, D3D11) on an Apple M5, macOS 27.2.1: the 0.5.1 launcher hung on a
half-made `cx` prefix with no window and an empty log. With the fix, that same prefix finished booting in 15 s and the
window appeared in 30 s; on `arm64` a prefix left by a hung boot gave a window in 37 s. On both variants a
single-player match started, the keyboard moved the character and the overlay opened and closed. The reporter of issue
47 (M3 Pro, macOS 15.8.3) confirmed 0.5.2: the games that had hung open, with SIP disabled too, except UNBEATABLE,
which opens and then exits with an error on loading (cause not known).
[ADR 0079](adr/0079-require-a-successful-prefix-boot.md) records how the launcher handles first boot and the inherited
environment.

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
[steam-client.md](../.agents/skills/steam-enabler/references/steam-client.md#ceg-custom-executable-generation), results in
[GAMES.md](GAMES.md)).

### DXMT fullscreen scaling after an emulated mode change (`arm64`)

Just Cause 2 (D3D10, DXMT) fills the screen at any saved resolution. The client surface DXMT presents into is on
win32u's list of used surfaces, one per swapchain, so its view follows the window after an emulated mode change
([0059](adr/0059-dxmt-surface-follows-the-window-on-arm64.md)). Measured through Steam on an Apple M5 with a
1470x956-point display, on the runtime built with the fix:

- Saved 1280x832: the image fills the screen. The trace shows the client surface created with `monitor_rect
  (0,0)-(1280,832)` and updated by win32u to `(0,0)-(1470,956)` after the mode change.
- 1024x768 (4:3): the image is centred with black bars left and right, not stretched. The trace shows `monitor_rect
  (98,0)-(1373,956)`: win32u's virtual-to-raw mapping already places a view of the right aspect ratio.
- The Steam overlay covers the whole screen at the saved 1280x832, and closing it gives input back to the game.
- Changing the resolution in the game's settings while it runs: 1024x768 shows the black bars, and going back to
  1280x832 fills the screen again.
- Sniper Elite 4 (DXMT on `arm64`) reaches its menu full screen with this runtime; its overlay covers the whole screen
  and gives input back when closed.

`smoke.sh` passes (`--variant=arm64`: 50 passed, 5 skipped, including the DXMT surface items; `--variant=cx`: 46
passed, 9 skipped). The `cx` variant is not affected by these surfaces: they are all on that list (read from its code,
not run). The Steam measurements above were taken with
one surface per window. With the per-swapchain surfaces, Just Cause 2 still starts full screen at the saved 1280x832;
the overlay and the in-game resolution change were not rerun. Not validated: DXMT games on `arm64` other than these two.

**Known issue: Just Cause 2 minimizes when it loses focus and comes back grey.** With the game active (clicked),
switching to another app runs `applicationDidResignActive`, the foreground moves to the desktop window, the game
restores the display mode (`ChangeDisplaySettings` with no flags) and calls `ShowWindow(SW_SHOWMINNOACTIVE)` (`cmd=7`),
and macOS miniaturizes the window. The game's own `WM_ACTIVATEAPP` handling does this: it happens on the runtime with
the per-swapchain surfaces and on the one before it. A game that was never activated does not minimize when the user
switches apps (0 of 6 runs, 3 on each runtime; see "Games start without being the active macOS app" in Known issues).

- Re-activating the app (the Cmd-Tab equivalent) does not restore the window. Clicking the game's tile in the Dock does:
  the window is deminiaturized, `SW_RESTORE` runs and the game sets the fullscreen display mode again.
- After that restore the screen stays dark grey with only a small Windows-style "Just Cause 2" caption at the top-left,
  and a click does not bring the image back. The game keeps running at about 83% CPU. Both runtimes do this.

Open, cause not investigated. Measured through Steam on the `arm64` variant with `WINEDEBUG=+win,+system,+macdrv`; the
click-before-switch case ran once per runtime; the `cx` variant was not tested.

### SteamStub games (BioShock): "Application load error (0x02)"

BioShock (app 7670, 32-bit, `.bind` section) exits before it loads any Steam client DLL. The trace
(`WINEDEBUG=+file,+reg,+loaddll`) shows it opening `Steam.dll` in its own folder and every parent up to `Z:\`, never
reading the registry. macOS Steam has no `legacycompat` files, so Gluon fetches Valve's from Valve's CDN and the
launcher places `Steam.dll` at the root of the game's Steam library, an ancestor of the game folder
([0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md)). Validated on BioShock: the file inside the
prefix, as Proton has it, did not help, and the same file in a folder above the game (or next to the exe) lets the
game start.

### Sniper Elite 4 exits under Rosetta 2 (x86 debug registers)

On `cx`, through Steam, the launcher renders (DXMT, with Wine Gecko for its news page) and PLAY starts
`SniperElite4_DX11.exe`; Steam's API starts (no `S_API FAIL`, `ActiveProcess\pid` alive), then the game exits about
8 s after its launcher with `ExitProcess(0x8850000A)`, before any window, D3D device or network connection, with
`GLUON_D3D11=dxmt` too. Its DRM sets hardware breakpoints in `Dr0`-`Dr7` and resumes with `EFLAGS.RF`, which Rosetta 2
does not emulate. The `arm64` variant implements them in FEX and Wine's ARM64EC context functions (`patches/fex`,
`patches/wine-arm64/ntdll-arm64ec-debug-registers.patch`, checked by `debug_registers_test.c` in `smoke.sh`), and the
game plays there through Steam; its quirk selects `arm64`. Two more causes surfaced on the way: Apple Clang's ARM64EC
varargs exit thunks break `secur32`'s TLS handshake (Wine for `arm64` is built with llvm-mingw), and Steam saw the game
as closed while its 32-bit launcher handed over to the 64-bit game, which the bridge's wait for every game process
fixes ([0054](adr/0054-bridge-stays-until-every-game-process-exits.md)).

### Install scripts (GTA V and every game with one)

macOS Steam ships no `iscriptevaluator.exe`, so the launcher runs Valve's copy, which setup fetches, in the game's
prefix ([0072](adr/0072-run-steams-install-script-evaluator-from-gluons-copy.md); what Steam runs:
[spec](../.agents/skills/steam-enabler/references/steam-client.md#install-script-evaluator)). On a Mac set up before that fetch existed,
`./scripts/fetch-legacycompat.sh` or Gluon.app's setup has to run once. On GTA V the script runs through Steam and
writes `InstallFolderSteam`, on a new prefix too; Grand Theft Auto IV's (12210) runs without an error. Not validated:
other games' scripts, and a Steam that ships its own evaluator.

### GTA V on the `arm64` variant

GTA V Legacy (271590) needs four fixes, each for a cause measured through Steam on an Apple M5:

- The Rockstar Games Launcher installer repaints without end, and Wine never let its timer through, so it hung after
  finishing its work ([0074](adr/0074-expired-timers-wait-for-one-paint.md), both variants).
- The launcher's pages come from a Chromium child process that presents into a window of the launcher
  ([0067](adr/0067-dxmt-swapchains-on-windows-of-another-process.md)).
- winemac hides DXMT's view when the game window paints through GDI, which left it black on focus
  (`patches/wine-arm64/winemac-dxmt-metal-view.patch`).
- FEX's self-modifying-code checks held gameplay at 1 fps, and are off for `GTA5.exe` alone
  ([0066](adr/0066-per-program-fex-options-from-quirks.md)).

BattlEye cannot run (no kernel driver under Wine), so the game's quirk adds Rockstar's `-nobattleye` switch for Story
Mode. Ruled out by measurement for the black window and the low frame rate: the Steam overlay, Proton's
`WINE_ALERT_SIMULATE_SCHED_QUANTUM` and shader compilation. On `cx` the installer stopped at 0% CPU, not
diagnosed and not tried since the timer fix.

The Rockstar launcher started from Steam runs the game at once, blocks its window meanwhile and exits with it. Home
opens it alone from the game's card ([open another program](CONFIGURATION.md#open-another-program-in-a-games-windows)),
resets a game's Windows ([reset](CONFIGURATION.md#reset-a-games-windows)) and shows the game's
[tips](CONFIGURATION.md#per-game-tips).

Known issue: in fullscreen the game's picture goes black (not diagnosed); a tip says to keep it windowed.

Cloud saves: the Rockstar launcher asks to enable them at the game's start, only while
`Documents/Rockstar Games/GTA V/Profiles` is empty, and answering Enable downloads them. Its settings list no installed
titles, so they are no place to enable them.

Uploading a save after play needs `ntdll-short-write-status-alignment.patch` on `arm64`. Wine completes the rest of a
short non-blocking send in the background and wrote its status to an address that depends on the size of the rest; the
write faults for 3 of 16 alignments, and the `select()` the launcher's network thread waits in fails. The launcher then
shows "Cloud Sync Error" (`HTTP Code: 400, Reason: 18` in `socialclub_launcher.log`), which is its own code for a failed
send, not the server's answer. Without the patch the same save failed to upload two of two times; with it, two of two
uploads passed, each with short writes whose old address would have faulted. `socket_short_write_test.c` in `smoke.sh`
checks it.

Known issue, both variants: when the peer ends its side of a connection, `select()` also reports the socket in
`exceptfds`, which Windows keeps for failed connects and out-of-band data. macOS's `poll()` returns `POLLPRI` at the end
of a stream, and Wine's server takes it for out-of-band data. No game is known to fail from it; not fixed.

The launcher's tray icon opens its window only on a double click, which macOS 27 does not report for status items, so
`winemac-tray-double-click.patch` (both variants) derives it
([0068](adr/0068-derive-tray-icon-double-clicks-from-timing.md)).

Validated through the real app and Steam (seen on screen):

- **Other programs** lists the Rockstar launcher's shortcut and opens it alone with its full UI, and Steam does not take
  it for the game. The same command opens it with Steam closed.
- The `gluon runprogram` process ends when the prefix empties.
- **Reset this game's Windows** refuses while a program runs in the prefix, then moves both prefixes to the Trash, keeps
  the runtime choice, and the next start builds a new prefix. The prefix put back from the Trash works, with its Rockstar
  sign-in and saves.
- The tips sheet at the game's start (Gluon.app opened with a pending tip), the **Show tips** dialog and the pt-BR texts.
- The quirk's `-nobattleye` appears once on the game's command line, and GTA V reaches its menu.
- The install script runs and writes `InstallFolderSteam`.
- The Rockstar launcher installs on a new prefix (five of five: three with an earlier build of the timer fix, two with
  the committed patch).
- On a new prefix the launcher signs in through the linked Steam account without asking for a password, its cloud saves
  prompt downloads the saves, and the game opens in an 800x600 window with its picture and loads one of them.
- A save made in the game uploads after quitting, and the game, the launcher and Wine then close by themselves.
- The launcher's pages show in place with the layers at their client surface's `monitor_rect`.
- With `cx` as the default and no choice for the game, GTA V starts on `arm64` through its quirk.
- A click that activates the game's window leaves its picture shown.
- Story Mode loads a save and runs at 41 to 47 fps indoors with the `SMCChecks` option from the quirk, windowed, while
  the Mac was also compiling; the keyboard moves the character.
- A double click on the tray icon shows the launcher's window, behind the game's.

Not validated:

- Whether the last build is slower outdoors. The same save on a street, 1280 wide and windowed, ran at 22 to 23 fps with
  an iPad connected through Sidecar and at 23 to 31 without it, while a container VM was running and swap was nearly
  full. An earlier build of the branch ran at 32 to 36 fps on a street the same day, on another run. The two builds were
  not compared under the same load.
- `-windowed` as a launch argument, to keep a user's fullscreen setting from giving a black window.
- The tips sheet while Gluon.app is already running.
- `cx`, for all of the above.
- The program failure dialog.
- Free roam and long play.
- Through Steam, the tray double click timed by the click's `NSEvent`: the double click above was seen with the click
  timed when handled, and nothing automated checks the tray decision.

Grand Theft Auto IV (12210) uses the same launcher: its install script, the launcher and the sign-in work on `arm64`,
then the fullscreen window of `GTAIV.exe` stayed black for over two minutes at about 100% CPU in the game's own code. Not
diagnosed.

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
- **Runtime catalog key:** generate the key pair with `./scripts/sign-catalog.sh keygen <seed file>`, put the printed
  public key into `CatalogPublicKey.embedded` (`components/app/Sources/GluonCore/Domain/CatalogPublicKey.swift`), and
  store the seed as the repository secret `GLUON_CATALOG_SIGNING_KEY` ([RELEASING.md](RELEASING.md#the-runtime-catalog-key)).
  Until then the embedded key is empty, Gluon.app trusts no catalog, and the catalog job of `runtime.yml` fails its
  check against the app's key.
- **Daily Steam client check:** turn on **Settings > Actions > General > Allow GitHub Actions to create and approve pull
  requests** in the GitHub repository, or `steam-client.yml` cannot open its pull requests.
