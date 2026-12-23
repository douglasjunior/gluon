# 0069 — Gluon.app opens another program in a game's Windows

- Status: Proposed
- Date: 2026-12-20

## Context and Problem Statement

A game's Wine prefix often holds a third-party launcher (Rockstar Games Launcher, Ubisoft Connect, the EA app). Started
from Steam, such a launcher runs the game at once, blocks its own window while the game runs and exits with it, so its
settings cannot be reached. On Windows the user opens the launcher from the Start menu instead.
Nothing in Gluon opens a program in a prefix without a game start: `gluon run` takes no runtime lock, keeps no log, and
the app would have to spell Steam's variables and repeat the launcher's choice of runtime, variant and settings.

## Considered Options

- Launch options or `%command%` wrappers in Steam: not for normal users, and Steam on macOS runs no shell.
- Run `gluon run` from the app: no runtime lock (ADR 0057 says the app must not replace a runtime a program runs on),
  no log, and `D3D12Routing` would scan the program as if it were the game: a launcher built on a web engine can look
  like a Direct3D 12 title and move the run to another runtime or backend than the game's, and the prefix would receive
  other backends' DLLs.
- The app computes the variant, environment and Wine command itself: duplicates `EnvBuilder` and `PrefixSetup` and
  drifts from the game's.
- Start the program through Steam (a non-Steam shortcut, a second launch config): needs Steam running and edits the
  user's library.
- Run it behind `gluon_bridge.exe`: it needs Steam and waits for the whole prefix, which is what makes the launcher
  unusable from Steam in the first place.
- List programs from the uninstall registry keys or by scanning `Program Files`: no main executable, redistributables
  and helpers in the lists, and a registry Wine flushes lazily.
- Parse the `.lnk` files in the app (MS-SHLLINK), map the target to a host path and start the executable: a second
  implementation of what Wine's shell already does as Windows does (target, arguments, working directory, environment
  variables in the path, shortcuts without a path), and each gap is a program that does not start.
- A Gluon verb that hands the file to Wine's own shell, with Steam's per-game variables (chosen).

## Decision Outcome

Chosen option: "a Gluon verb", `gluon runprogram <host path> [args...]`, started by Gluon.app from the tool folder
Steam's `gluon_proton` links to.

- **The verb.** `Launcher` runs `wine start.exe /unix <path> [args...]`. Wine's `start.exe` (`programs/start/start.c`)
  takes the Unix path (`/unix`) and hands it to `ShellExecuteEx`, which opens an executable, or a `.lnk` through
  shell32's shortcut handler with the shortcut's target, arguments and working directory, as the Windows Start menu
  does. Without `/wait` the launcher's `start.exe` returns as soon as the program is started, and a start that fails
  gives a non-zero status. `/wait` would not do: `start.exe` waits only for the process it created itself
  (`SEE_MASK_NOCLOSEPROCESS`), and for a shortcut shell32 starts the target inside `ShellLink_InvokeCommand` without
  returning its process, so `/wait` ends at once. The launcher therefore waits for the prefix's `wineserver` instead
  (`wineserver -w`, Proton's way to wait for a prefix): it holds the shared `RuntimeLock` and the log until the
  program, and anything the program started, has ended and the server has exited, a few seconds later.
- **The exit status.** `gluon runprogram` ends with 69 (`ProgramRun.failureStatus`, `EX_UNAVAILABLE`) when the
  program did not open, whatever stopped it: no runtime, a runtime being replaced, a prefix that cannot be set up, or a
  `start.exe` that failed. Otherwise it ends with 0. Gluon.app reports exactly that status. No status of a Windows
  program reaches the launcher, because `start.exe` returns once the program has started, and 69 is no signal number,
  which is what the app sees of a launcher that was killed. Telling the two apart by how soon the launcher ended was
  rejected: a slow prefix setup ends late, and a program's own start can end early.
- **What the program shares with the game.** Everything the game's launch computes: runtime, variant, settings, quirk
  defaults, FEX options by program name, prefix setup. The routing (`D3D12Routing`) is never decided from the argument,
  so the program cannot change the runtime, the backends or the DLLs placed in the game's prefix. It follows what the
  game's last start recorded in `GameState` (the requirement and whether it was routed to D3DMetal), which is also what
  Home resolves the game's runtime from, so the two cannot disagree, and a game that is Direct3D 11 or 12, or on
  D3DMetal, only by a launch option is followed the same way. A requirement recorded with no routing beside it counts as
  routed to D3DMetal, since that is how it came to be; with nothing required and no start recorded, only GLUON_D3D11 as
  the per-game table sets it counts. Routing the program again on the recorded command line was rejected: the launch
  options that set variables are not on it. The verb never records anything about the game, never applies `exe_replace`,
  has no bridge and no overlay (the overlay is the game's, through Steam), and writes its own log, one per game
  ([CONFIGURATION.md](../CONFIGURATION.md#open-another-program-in-a-games-windows)), so `last-run.log` stays the game's.
- **The prefix is the one the game left.** `runprogram` never switches, creates or parks a prefix
  (`Verb.switchesPrefix`): when the active prefix is missing or belongs to another variant than the resolved one, the
  launcher refuses before anything moves and ends with the failure status. Only a start of the game, or another of
  Steam's runs, moves prefixes (`PrefixSlots`).
- **The variables.** `ProgramRun.environment` in GluonKit is the single owner of the Steam variable names the app
  passes (`SteamAppId`, `SteamGameId`, `STEAM_COMPAT_DATA_PATH`, `STEAM_COMPAT_INSTALL_PATH`); the launcher finds the
  Steam client itself. From its own environment the app passes on only the user's session (home, login, language,
  temporary folder, search path) and where Gluon's files are (`ProgramRun.passesOn`, an allow-list), so a variable of
  the shell that started the app (`GLUON_VARIANT`, `GLUON_RUNTIME_ROOT`, `WINEDEBUG`, `DYLD_*`) cannot move the
  program off the game's runtime or settings.
- **A program is not the game.** The launcher reads the app id for its own decisions (variant, quirks, prefix), but
  the Wine process of a program gets no variable that says "this is game X": `SteamAppId`, `SteamGameId`,
  `SteamOverlayGameId` and `STEAM_COMPAT_APP_ID` are removed from its environment after it is built
  (`ProgramRun.gameIdentityKeys`, the single owner). Measured with the Rockstar Games Launcher opened from Home before
  this: it logged "Creating Steam min mode launch / Steam App Id: 271590", tried to start GTA V (error 7002.1) and
  exited, and Steam's console log showed "Game process added: AppID 271590" for the launcher's pid, because
  lsteamclient (`SteamAppId`, `SteamGameId`) registered it as the game. `STEAM_COMPAT_DATA_PATH` and
  `STEAM_COMPAT_INSTALL_PATH` stay: Wine ignores them, and lsteamclient reads only `STEAM_COMPAT_CLIENT_INSTALL_PATH`
  (Proton source, which the launcher sets for the game and for the program alike).
- **What Home lists.** The programs in the game's prefix as Windows lists them: the Start menu shortcuts of all users
  and of each real profile, then the Desktop, without shortcuts named `Uninstall...`, one entry per title.
  A menu entry names a program,
  not a file: its file is looked up by title in the prefix that is active when it is chosen, because each runtime's
  prefix has its own paths. "Other program..." opens a file picker in the prefix for anything without a shortcut. A game without a prefix has no
  entry: the feature never creates one.
- **Rules.** A runtime that is not installed offers the existing download. A prefix of another variant than the one the
  program would use is refused by Home before the launcher is run: while a `wineserver` runs in it, with a request to
  close the game first, and otherwise with a request to start the game from Steam once, which switches the prefix. When
  the prefix is on the runtime the last start's launch options chose (`GameState.launchOptionsVariant`), a start would
  not switch it, and Home asks instead to remove those options. The server's socket is found from the prefix folder's
  device and inode and counts when it accepts a connection (`GamePrefix.hasLiveServer`). The game may be running, and
  Steam need not be. One program is open per game at a time: two launchers starting together would set the same prefix
  up twice and truncate the same log.
- **What protects a program started while Steam starts the game.** The check and the start are not atomic. The program
  moves no prefix, but Steam can start the game on another variant after the launcher checked the prefix, and that
  start renames the prefix under the program. Both launchers take the shared `RuntimeLock`, which only keeps Gluon.app
  from replacing the runtime, and nothing orders two launchers that set the same prefix up at once. These races remain;
  `PrefixSlots` leaves each prefix whole under one name in every step, and the next launch finishes a stopped switch.

### Consequences

- Good: the launcher's settings are reachable from Home with the runtime and prefix the game uses, with no terminal.
- Good: shortcuts behave as on Windows without Gluon reading their format.
- Good: one more verb, but the same `context`/`prepare` path as the game, so the program cannot drift from it.
- Bad: after the game's runtime changes, no program opens until the game has been started once from Steam.
- Bad: Steam's launch options do not reach a program, so a game that runs on a runtime only through them gets its
  programs refused until the options are removed or that runtime is chosen in Gluon.app.
- Bad: the launcher stays up while anything runs in the prefix, including a game started from Steam; the app shows the
  program as running until then.
- Bad: a program shares the game's prefix state and can break it, as on Windows. Quitting Gluon.app does not stop it.
- Bad: nothing is known about programs that call Steamworks without Steam running; they show their own error.

## More Information

[CONFIGURATION.md](../CONFIGURATION.md#open-another-program-in-a-games-windows),
[ARCHITECTURE.md](../ARCHITECTURE.md), [ADR 0057](0057-downloaded-runtimes-and-per-game-variant.md) (runtime and prefix slots).
Wine's `start.exe` and shell32 are the pinned Wine's own (`wine-12.0-rc2` and the `cx` sources).
