# GTA V and install scripts

What GTA V (and Grand Theft Auto IV, same launcher) needs and what was validated, and how Steam's install scripts run.

## GTA V on the `arm64` variant

GTA V Legacy (271590) needs four fixes, each for a cause measured through Steam on an Apple M5:

- The Rockstar Games Launcher installer repaints without end, and Wine never let its timer through, so it hung after
  finishing its work ([0074](../../../../docs/adr/0074-expired-timers-wait-for-one-paint.md), both variants).
- The launcher's pages come from a Chromium child process that presents into a window of the launcher
  ([0067](../../../../docs/adr/0067-dxmt-swapchains-on-windows-of-another-process.md)).
- winemac hides DXMT's view when the game window paints through GDI, which left it black on focus
  (`patches/wine-arm64/winemac-dxmt-metal-view.patch`).
- FEX's self-modifying-code checks held gameplay at 1 fps, and are off for `GTA5.exe` alone
  ([0066](../../../../docs/adr/0066-per-program-fex-options-from-quirks.md)).

BattlEye cannot run (no kernel driver under Wine), so the game's quirk adds Rockstar's `-nobattleye` switch for Story
Mode. Ruled out by measurement for the black window and the low frame rate: the Steam overlay, Proton's
`WINE_ALERT_SIMULATE_SCHED_QUANTUM` and shader compilation. On `cx` the installer stopped at 0% CPU, not
diagnosed and not tried since the timer fix.

The Rockstar launcher started from Steam runs the game at once, blocks its window meanwhile and exits with it. Home
opens it alone from the game's card ([open another
program](../../../../docs/CONFIGURATION.md#open-another-program-in-a-games-windows)), resets a game's Windows
([reset](../../../../docs/CONFIGURATION.md#reset-a-games-windows)) and shows the game's
[tips](../../../../docs/CONFIGURATION.md#per-game-tips).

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
([0068](../../../../docs/adr/0068-derive-tray-icon-double-clicks-from-timing.md)).

Validated through the real app and Steam (seen on screen):

- **Other programs** lists the Rockstar launcher's shortcut and opens it alone with its full UI, and Steam does not take
  it for the game. The same command opens it with Steam closed.
- The `gluon runprogram` process ends when the prefix empties.
- **Reset this game's Windows** refuses while a program runs in the prefix, then moves both prefixes to the Trash,
  keeps the runtime choice, and the next start builds a new prefix. The prefix put back from the Trash works, with its
  Rockstar sign-in and saves.
- The tips sheet at the game's start (Gluon.app opened with a pending tip), the **Show tips** dialog and the pt-BR
  texts.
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
then the fullscreen window of `GTAIV.exe` stayed black for over two minutes at about 100% CPU in the game's own code.
Not diagnosed.

## Install scripts (GTA V and every game with one)

macOS Steam ships no `iscriptevaluator.exe`, so the launcher runs Valve's copy, which setup fetches, in the game's
prefix ([0072](../../../../docs/adr/0072-run-steams-install-script-evaluator-from-gluons-copy.md); what Steam runs:
[spec](../../steam-enabler/references/steam-client.md#install-script-evaluator)). On a Mac set up before that fetch
existed, `./scripts/fetch-legacycompat.sh` or Gluon.app's setup has to run once. On GTA V the script runs through Steam
and writes `InstallFolderSteam`, on a new prefix too; Grand Theft Auto IV's (12210) runs without an error. Not
validated: other games' scripts, and a Steam that ships its own evaluator.
