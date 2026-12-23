# 0053 — Game drive S: like Proton

- Status: Accepted
- Date: 2026-12-13

## Context and Problem Statement

A game installed in the default macOS Steam library lives at
`/Users/<user>/Library/Application Support/Steam/steamapps/common/<game>`, which Wine names
`Z:\Users\<user>\Library\Application Support\Steam\steamapps\common\<game>`. Crash Bandicoot N. Sane Trilogy (Steam
731490) loads its menu and intro, but its first level never loads: the game logs
`[Streaming] Unloaded FAILED chunk 'l101_nsanitybeach:GlobalChunk' in 240459ms (pending: 240420ms)`, the level's `.pak`
is never opened and the screen stays black. ProtonDB reports the same symptom for games in deep install paths, fixed by
`PROTON_SET_GAME_DRIVE`. Adding `dosdevices/s:` pointing at the Steam library root by hand made the level load in 2.2 s
and the game ran at 60 fps. Which games break on a long path is not known beforehand, so a per-game fix is the wrong
shape.

## Considered Options

- A quirk for app 731490 (a per-game fix for a property of the path, not of the game).
- Shorten the path by moving the game (not Gluon's to do: the library is Steam's and the user's).
- The game drive: do what Proton does for every game.

## Decision Outcome

Chosen option: "The game drive". Proton's `gamedrive` option is on for every game (`default_compat_config`) and
`setup_game_dir_drive` makes `dosdevices/s:` a link to the parent of the library's `steamapps` folder
(`try_get_game_library_dir`, `get_validated_steamapps_parent`: the first entry of `STEAM_COMPAT_LIBRARY_PATHS` found in
`STEAM_COMPAT_INSTALL_PATH`, resolved, named `steamapps`, parent writable and on the same device). The link is
created, replaced or removed on every launch (`setup_dir_drive`). Gluon does the same from `PrefixSetup.prepare`:
`GameLibrary` finds and checks the game's library, `GameDrive` decides what the link becomes (`target`) and makes it so
(`sync`), through `Ops`, so it appears in a dry run.

No change is needed in Wine. Wine turns a Unix path into a Windows one in `find_drive_nt_root` (`dlls/ntdll/unix/file.c`,
reached from `unix_to_nt_file_name`): it starts at the full path, walks up one component at a time and takes the first
directory whose device and inode equal a drive's (`get_drives_info`, which stats each `dosdevices` link). The deepest
drive wins, so the game's path becomes `S:\steamapps\common\<game>` while `Z:` still covers everything else.

`GameLibrary` is the one owner of "the Steam library that holds the game": the drive points at it and `LegacyCompat`
puts `Steam.dll` at its root ([0039](0039-valve-legacycompat-files-fetched-from-valve.md)). It reads only
`STEAM_COMPAT_INSTALL_PATH` ([spec](../../.agents/skills/steam-enabler/references/steam-client.md#environment-steam-passes-to-gluon)): the library is the
folder that holds the last `steamapps` component followed by `common` in that path, normalized, then checked as Proton
checks it. Proton's `STEAM_COMPAT_LIBRARY_PATHS` adds nothing to this: every entry Proton can choose is that same
ancestor of the install path, so a second source would only be a second way to get it wrong. It would also miss where it
is needed: the `run` steps the enabler starts for a CEG game ([0055](0055-run-steams-ceg-steps-like-steam-for-linux.md))
carry the install path and not the library paths, and with them the drive must stay so that `SteamService.exe` sees the
game where the game itself runs.

The registry keeps naming the macOS Steam folder through `Z:` (`SteamPath`, `SteamExe`, `InstallPath`, written by
`SteamRegistry`) on purpose: Hogwarts Legacy's Denuvo layer reads `SteamPath` and opens the real Steam folder
([0055](0055-run-steams-ceg-steps-like-steam-for-linux.md)), which is not in the game's library. Proton has the same
split: the game runs from `S:` while its `steam.exe` gives `SteamPath` as its own `C:\Program Files (x86)\Steam`
(`steam_helper/steam.c`).

Differences from Proton:

- The library comes from the install path alone, as above, and not from `STEAM_COMPAT_LIBRARY_PATHS`.
- A library that fails the checks gets no drive; Proton points the drive at the unchecked entry. A drive at a folder
  that is not a `steamapps` parent, not writable or on another device would name the game's path through a folder that
  Gluon did not validate, and without a drive the game runs from `Z:`, the state that is known.
- A launch that names no game (no `STEAM_COMPAT_INSTALL_PATH`) leaves the drive as it is; Proton removes it. Such a
  launch says nothing about the library, and the prefix belongs to one game (compatdata is per app). The drive is
  removed only when it is switched off or the game's library fails the checks.
- A hand-made `s:` link is replaced or removed at every launch, as Proton does. A real directory named `s:` is kept and
  reported (Proton replaces it), because Gluon never deletes a directory it did not create.
- Proton turns `gamedrive` off for one app, 4920 (Natural Selection 2), and its source records no reason. Gluon makes no
  such exception: the game is multiplayer, outside what Gluon runs, and nothing says what the exception fixes.

The switch `GLUON_GAME_DRIVE=0` removes the drive, as `PROTON_SET_GAME_DRIVE=0` does. It is a diagnostic switch: it
tells a path problem from another one, as `GLUON_NO_QUIRKS` does for quirks. Proton's `steamdrive` (`T:`) is not
adopted: nothing needs it.

### Consequences

- Good: a game in a deep library path runs from a short Windows path, the cause that held Crash N. Sane Trilogy's
  first level back, and every other game with the same property gets the same fix without a table entry.
- Good: a game that stores its own path (saves, configuration) stores `S:\...`, as under Proton, and the path does
  not depend on the user's name.
- Bad (not observed): a game that stored its own `Z:\Users\...` paths in a prefix created before the drive existed
  sees them as another location. A game saved in the library keeps a path that stays valid only while the library
  stays where it is.
- Bad: the library's parent must be writable and on the library's device, so a library at the root of a read-only or
  separate volume gets no drive, and `Steam.dll` is not placed in it (the launch reports it, as any failed placement).

## More Information

- Proton: `proton` script, `setup_game_dir_drive` and the functions above (Proton 164e0ccd).
- Wine: `find_drive_nt_root` and `unix_to_nt_file_name` in `dlls/ntdll/unix/file.c`.
- [CONFIGURATION.md](../CONFIGURATION.md) lists `GLUON_GAME_DRIVE`; [ARCHITECTURE.md](../ARCHITECTURE.md) places the step.
