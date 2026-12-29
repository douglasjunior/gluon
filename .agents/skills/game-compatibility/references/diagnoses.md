# Game diagnoses

Measured causes, and what was ruled out, for game and prefix problems, outside BioShock and GTA V.

Sections: prefix boot (issue 47), The Witcher 3 prefix layout, D3D12 DLL mix, Hogwarts Legacy, overlay FPS decay, CEG
(Just Cause 2), DXMT fullscreen scaling and minimize (Just Cause 2), app activation, Sniper Elite 4, Mirror's Edge,
Strange Brigade, Marvel's Spider-Man Remastered.

## A failed Wine boot leaves the game unable to start (issue 47)

With SIP disabled, Steam's inherited `DYLD_INSERT_LIBRARIES` can make dyld reject `steamloader.dylib` in the arm64e
`/usr/bin/arch` process. A failed `wineboot` could then leave Gluon to create `drive_c` and `dosdevices/s:`, which made
the next launch skip setup. Wine creates `drive_c` and its default drive links only when it creates `dosdevices`. On
macOS 27.2.1, the installed `cx` runtime's `wineboot -u` timed out at 45 seconds on separate copies of the incomplete
prefix with only `s:` and with `c:` added. Both runs wrote `.update-timestamp`. With both default links restored, boot
exited with status 0 in 8.7 seconds. On a fresh copy, `gluon run cmd /c ver` printed `Microsoft Windows 10.0.19045` in
10.4 seconds on the first launch and 1.1 seconds on the second, with the boot marker retained. With only `dosdevices/s:`
and no `drive_c`, the same command recovered fresh scratch prefixes on both variants. It printed the same Windows
version in 9.6 seconds on `cx` and 7.9 seconds on `arm64`. Both prefixes had the boot marker, the native
`system32/kernel32.dll` and all three drive links. A prefix whose first boot hung and was ended keeps
`.update-timestamp`, and on `cx` `wineboot -u` then ends with status 53, because nothing is installed for it to run.
Without that file it recovers, registry kept (28 s on `cx`, 24 s on `arm64`, six boots at once). Validated through Steam
with DEVOUR (Unity, D3D11) on an Apple M5, macOS 27.2.1: the 0.5.1 launcher hung on a half-made `cx` prefix with no
window and an empty log. With the fix, that same prefix finished booting in 15 s and the window appeared in 30 s; on
`arm64` a prefix left by a hung boot gave a window in 37 s. On both variants a single-player match started, the keyboard
moved the character and the overlay opened and closed. The reporter of issue 47 (M3 Pro, macOS 15.8.3) confirmed 0.5.2:
the games that had hung open, with SIP disabled too, except UNBEATABLE, which opens and then exits with an error on
loading (cause not known). [ADR 0079](../../../../docs/adr/0079-require-a-successful-prefix-boot.md) records how the
launcher handles first boot and the inherited environment.

## The Witcher 3 start-up crash (prefix layout bisect)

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
([0014](../../../../docs/adr/0014-prefix-profile-layout-and-steam-registry-keys.md)). msync, the Steam overlay and the
migrated saves were ruled out in an 18-run matrix.

## D3D12 on The Witcher 3 and Hogwarts Legacy (DLL mix)

The `Unhandled page fault on execute access to 0020019008070C10` was not NVIDIA Streamline or nvapi. With the default
`GLUON_D3D11=dxmt` the prefix gets DXMT's `dxgi.dll`, while GPTK's `d3d12.dll` expects D3DMetal's own `dxgi.dll`, so a
unix dispatch pointer is NULL. A ten-line `D3D12CreateDevice` test crashes identically unless `GLUON_D3D11=d3dmetal`.
Fix: [0012](../../../../docs/adr/0012-per-game-quirks-and-automatic-d3d12-detection.md). Deep Rock Galactic's `-dx12`
launch option crashed the same way ([0041](../../../../docs/adr/0041-d3d12-from-the-game-command-line.md)).

## Hogwarts Legacy launch crash

Two independent causes. (1) The game reads `HKCU\Software\Valve\Steam\SteamPath` and dereferences NULL when it is absent
(page fault about two seconds after Play); fixed by writing `SteamPath`/`SteamExe`/`InstallPath`. (2) The DXMT/D3DMetal
`dxgi` clash above. Denuvo itself works under Wine here.

## Steam overlay FPS decay on OpenGL titles

Valve's overlay streams its vertex data with thousands of tiny `glBufferSubData` calls per frame; on Apple's
Metal-backed OpenGL each one forces a command-buffer submit. Fixed by the OpenGL fix in
[0027](../../../../docs/adr/0027-own-overlay-shim.md). Minimize/restore, App Nap, msync and wined3d `csmt` were tested
and are not the cause.

## Steam CEG on macOS (Just Cause 2)

CEG games kept the holes in their executable because macOS Steam leaves out the steps Steam for Linux runs for a
compatibility tool; the enabler runs them with Valve's `steamservice.exe` and a Wine patch keeps the service module
under Steam's timeout ([0055](../../../../docs/adr/0055-run-steams-ceg-steps-like-steam-for-linux.md), measurements in
[steam-client.md](../../steam-enabler/references/steam-client.md#ceg-custom-executable-generation), results in
[GAMES.md](../../../../docs/GAMES.md)).

## DXMT fullscreen scaling after an emulated mode change (`arm64`)

Just Cause 2 (D3D10, DXMT) fills the screen at any saved resolution. The client surface DXMT presents into is on
win32u's list of used surfaces, one per swapchain, so its view follows the window after an emulated mode change
([0059](../../../../docs/adr/0059-dxmt-surface-follows-the-window-on-arm64.md)). Measured through Steam on an Apple M5
with a 1470x956-point display, on the runtime built with the fix:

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
switches apps (0 of 6 runs, 3 on each runtime; see "Games start without being the active macOS app" below).

- Re-activating the app (the Cmd-Tab equivalent) does not restore the window. Clicking the game's tile in the Dock does:
  the window is deminiaturized, `SW_RESTORE` runs and the game sets the fullscreen display mode again.
- After that restore the screen stays dark grey with only a small Windows-style "Just Cause 2" caption at the top-left,
  and a click does not bring the image back. The game keeps running at about 83% CPU. Both runtimes do this.

Open, cause not investigated. Measured through Steam on the `arm64` variant with `WINEDEBUG=+win,+system,+macdrv`; the
click-before-switch case ran once per runtime; the `cx` variant was not tested.

## Games start without being the active macOS app (`arm64`)

Seen in every game tested: after Steam launches a game, `lsappinfo front` still reports Steam Helper and the macOS menu
bar stays visible under the game's window. The game's Wine app becomes active when the user clicks in its window.
Accepted: one click fixes it. A game that was never activated never gets the deactivation either, so it does not
minimize on an app switch (Just Cause 2, under "DXMT fullscreen scaling").

## Sniper Elite 4 exits under Rosetta 2 (x86 debug registers)

On `cx`, through Steam, the launcher renders (DXMT, with Wine Gecko for its news page) and PLAY starts
`SniperElite4_DX11.exe`; Steam's API starts (no `S_API FAIL`, `ActiveProcess\pid` alive), then the game exits about
8 s after its launcher with `ExitProcess(0x8850000A)`, before any window, D3D device or network connection, with
`GLUON_D3D11=dxmt` too. Its DRM sets hardware breakpoints in `Dr0`-`Dr7` and resumes with `EFLAGS.RF`, which Rosetta 2
does not emulate. The `arm64` variant implements them in FEX and Wine's ARM64EC context functions (`patches/fex`,
`patches/wine-arm64/ntdll-arm64ec-debug-registers.patch`, checked by `debug_registers_test.c` in `smoke.sh`), and the
game plays there through Steam; its quirk selects `arm64`. Two more causes surfaced on the way: Apple Clang's ARM64EC
varargs exit thunks break `secur32`'s TLS handshake (Wine for `arm64` is built with llvm-mingw), and Steam saw the game
as closed while its 32-bit launcher handed over to the 64-bit game, which the bridge's wait for every game process
fixes ([0054](../../../../docs/adr/0054-bridge-stays-until-every-game-process-exits.md)).

## Mirror's Edge white 3D scene

At the display's native size (1470x956) the 3D scene renders white: menus and the HUD draw, the
scene is white, fullscreen and windowed; 1280x720, 1440x900 and 1470x900 (windowed) render with the same effects. It
is not MSAA or floating-point render targets (each turned off at 1470x956, still white). A standalone D3D9 sample with
a back buffer the size of the screen and back-buffer reads does not reproduce it, and `+d3d9` traces of a white and a
correct run show the same device, render target and depth-stencil creation, so the trigger may not be the resolution
alone. Cause unknown; 1440x900 renders with every effect.

## Strange Brigade white launcher

Its 64-bit HTML launcher (ieframe and jscript on Wine Gecko) loops on
handled access violations inside Gecko's 64-bit `xul.dll` (+0xa31b17) while painting, with D3DMetal, DXMT or wined3d
routing alike. Gecko's 32-bit and 64-bit document loading work (Sniper Elite 4 and 5 launchers, smoke items).

## Marvel's Spider-Man Remastered exits at start

The game exits at start: `__fastfail` (`c0000409`) about 2 s after launch, inside its
runtime-decrypted code and before any graphics DLL loads; the overlay shim and msync were ruled out.
