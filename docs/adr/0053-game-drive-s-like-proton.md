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

Chosen option: "The game drive". Proton's `gamedrive` option is on for every game (`default_compat_config`, removed only
for one app) and `setup_game_dir_drive` makes `dosdevices/s:` a link to the parent of the library's `steamapps` folder
(`try_get_game_library_dir`, `get_validated_steamapps_parent`: the first entry of `STEAM_COMPAT_LIBRARY_PATHS` that
holds `STEAM_COMPAT_INSTALL_PATH`, resolved, named `steamapps`, parent writable and on the same device). The link is
created, replaced or removed on every launch (`setup_dir_drive`). `GameDrive` in the launcher does the same from
`PrefixSetup.prepare`: a `target(env:)` and one effect, `sync`, which goes through `Ops` and so appears in a dry run.

No change is needed in Wine. Wine turns a Unix path into a Windows one in `find_drive_nt_root` (`dlls/ntdll/unix/file.c`,
reached from `unix_to_nt_file_name`): it starts at the full path, walks up one component at a time and takes the first
directory whose device and inode equal a drive's (`get_drives_info`, which stats each `dosdevices` link). The deepest
drive wins, so the game's path becomes `S:\steamapps\common\<game>` while `Z:` still covers everything else.

macOS Steam passes the same form as on Linux: `STEAM_COMPAT_LIBRARY_PATHS=<home>/Library/Application Support/Steam/steamapps`
and `STEAM_COMPAT_INSTALL_PATH=<home>/Library/Application Support/Steam/steamapps/common/<game>` (observed in the
launcher's environment through Steam), so the drive comes from Proton's own path and nothing else is needed.

Differences from Proton:

- The match is by whole path components and not by substring.
- A library that fails the checks gets no drive; Proton points the drive at the unchecked entry. A drive at a folder
  that is not a `steamapps` parent, not writable or on another device would name the game's path through a folder that
  Gluon did not validate, and without a drive the game runs as it did before this change (`Z:`), the state that is known.
- A hand-made `s:` link is replaced or removed at every launch, as Proton does. A real directory named `s:` is kept and
  reported (Proton replaces it), because Gluon never deletes a directory it did not create.

The switch `GLUON_GAME_DRIVE=0` removes the drive, as `PROTON_SET_GAME_DRIVE=0` does. It tells a path problem from
another one, as `GLUON_NO_QUIRKS` does for quirks, and it is the way back for a game that saved `Z:\Users\...` paths
before the drive existed. Proton's `steamdrive` (`T:`) is not adopted: nothing needs it.

### Consequences

- Good: a game in a deep library path runs from a short Windows path, the cause that held Crash N. Sane Trilogy's
  first level back, and every other game with the same property gets the same fix without a table entry.
- Good: a game that stores its own path (saves, configuration) now stores `S:\...`; this is what Proton does and it
  does not depend on the user's name.
- Bad: a game that stored `Z:\Users\...` paths before this change sees them as another location; `GLUON_GAME_DRIVE=0`
  gives the old path back. A game saved in the library moves to a path that stays valid only while the library stays
  where it is.
- Bad: the library's parent must be writable and on the library's device, so a library at the root of a read-only or
  separate volume gets no drive.

## More Information

- Proton: `proton` script, `setup_game_dir_drive` and the functions above (Proton 164e0ccd).
- Wine: `find_drive_nt_root` and `unix_to_nt_file_name` in `dlls/ntdll/unix/file.c`.
- [CONFIGURATION.md](../CONFIGURATION.md) lists `GLUON_GAME_DRIVE`; [ARCHITECTURE.md](../ARCHITECTURE.md) places the step.
