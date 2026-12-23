# 0072 — Run Steam's install script evaluator from Gluon's copy of Valve's file

- Status: Proposed
- Date: 2026-12-20

## Context and Problem Statement

Before it starts a game, Steam turns the install scripts of the game and of its redistributables (`installscript.vdf`,
Steamworks Common Redistributables) into `legacycompat/evaluatorscript_<app>.vdf` and, for a game run by a
compatibility tool, runs `<tool> run <steam>/legacycompat/iscriptevaluator.exe legacycompat\evaluatorscript_<app>.vdf`.
The scripts hold registry keys and "Run Process" steps (Visual C++ and DirectX redistributables, Social Club and the
Rockstar Games Launcher installers).

Measured through Steam on GTA V (app 271590), the launcher receives exactly that command line, with the working folder
`Steam.AppBundle/Steam/Contents/MacOS`, the game's `STEAM_COMPAT_*` variables, and the script present at that moment
(four steps: GTA V's registry key and its installers, and the two redistributable steps of app 228980). The
evaluator does not exist: the macOS client's `legacycompat` folder is empty, so Wine failed and Steam logged
`Standalone evaluator returned error code` on every launch. Steam repeats the step at each launch while it fails. For
GTA V the consequence was that `HKLM\SOFTWARE\Rockstar Games\Grand Theft Auto V\InstallFolderSteam` never existed in
the prefix.

Linux Steam fills `legacycompat` from `bins_misc_ubuntu12` ([0039](0039-valve-legacycompat-files-fetched-from-valve.md)),
which holds `iscriptevaluator.exe`; Proton's `proton` script has no evaluator code, it runs the path Steam names like any
program. Valve's evaluator needs two things Linux gives it: it converts host paths itself (it imports
`wine_get_dos_file_name`), and it runs every "Run Process" step through `legacycompat\SteamService.exe`, relative to
its working folder. Run with Steam's working folder under Gluon it stopped on a Wine "File not found" box and never
returned (reproduced with a script whose only step was a harmless program in a scratch prefix).

## Considered Options

- Write `iscriptevaluator.exe` and `SteamService.exe` into Steam's `legacycompat` folder. Rejected: it is inside
  `Steam.app`'s bundle, which Gluon never writes to.
- Apply the scripts in the launcher (parse the VDF, write the registry, run the installers). Rejected: it would copy
  Valve's logic, with its checks of `hasrunkey`, OS requirements and progress files, and drift from it.
- Run Valve's evaluator from Gluon's own folder.

## Decision Outcome

Chosen option: "Run Valve's evaluator from Gluon's own folder", the Linux strategy (Valve's evaluator, the tool only
runs it) with Gluon's files instead of Steam's.

- Setup fetches `iscriptevaluator.exe` with the existing legacycompat fetch (`LegacyCompat.files`, home app support,
  next to `SteamService.exe`), same package, checks and offline behavior as 0039.
- For the verb `run`, when the program is `iscriptevaluator.exe` in a folder named `legacycompat` and that file does
  not exist, the launcher runs Gluon's copy instead, with the script argument written as a full `Z:\` path (the script
  is relative to Steam's folder) and the working folder set to Gluon's app-support folder, whose `legacycompat` holds
  `SteamService.exe`. A Steam that ships its own evaluator is left alone. A copy that was not fetched is a `gluon:`
  notice and the run fails as before.
- It runs as every `run` does, in the game's prefix with its variant and settings (from `STEAM_COMPAT_DATA_PATH` and
  the app id), except for the routing (`D3D12Routing`): the evaluator's own command line says nothing about the game, so
  it follows, unlike any other `run`, what the game's previous start recorded (in `GameState`, as for
  [0069](0069-open-another-program-in-a-games-windows.md)): Steam runs the script before the start it belongs to, so
  nothing newer exists. Registry keys and installers then land in the prefix that previous start used. The scripts of
  redistributables (228980) run in the same prefix.

### Consequences

- Good: the game's install script takes effect (validated on GTA V: no failure in Steam's log,
  `InstallFolderSteam`, the Rockstar `Steam\SDK` and `Steam\Launcher` keys and the redistributable keys in the
  prefix), with no change to Steam's files.
- Good: the installers Steam wants run once; Steam's `hasrunkey` checks skip them afterwards.
- Bad: the first launch after setup waits for them (about 25 seconds for GTA V).
- Bad: `SteamService.exe` writes `service_log.txt` into Gluon's `legacycompat` folder; the next fetch replaces the
  folder.
- Bad: a game that was never started has recorded nothing. The script then goes to the prefix Gluon picks without the
  game's command line (the user's choice, the quirk, the default, and D3DMetal where the quirk table names it), which
  is not the game's when its command line or install turns out to require another runtime.
- Bad: the first run after the launch options change goes by the previous start, so its keys and installers can land in
  the other variant's prefix. Steam does not give the evaluator the launch options at all, so for a game they keep on
  another runtime (`GLUON_VARIANT`) the script runs in the prefix of Gluon's own pick, and the game's prefix does not
  get it.
- Bad: the evaluator has no bridge to Steam, as with any `run`; a step that needs the client is untested.

## More Information

[0039](0039-valve-legacycompat-files-fetched-from-valve.md) (amended: one more file),
[0055](0055-run-steams-ceg-steps-like-steam-for-linux.md) (`SteamService.exe`), Proton's `proton` script and Steam for
Linux's `legacycompat` folder.
