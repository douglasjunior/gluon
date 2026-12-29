# 0014 — Prefix profile layout (real `crossover`, `steamuser` link) and Steam registry keys

- Status: Amended by [0039](0039-valve-legacycompat-files-fetched-from-valve.md), [0040](0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)
- Date: 2026-11-29

## Context and Problem Statement

Steam resolves Windows cloud roots under `<compatdata>/<appid>/pfx/drive_c/users/steamuser` (Proton convention), and the
save-migration step needs real directories for Documents and AppData. The CodeWeavers base always names Wine's profile
`crossover`. Separately, Hogwarts Legacy reads `HKCU\Software\Valve\Steam\SteamPath` and dereferences NULL when it is
absent.

## Considered Options

- A real `steamuser`, with `crossover` as a symlink to it.
- Force the Wine user name (not possible on the CodeWeavers base) or edit the registry profile list (invasive).
- Inverted layout: keep Wine's own profile as the real directory and make `steamuser` (and other profile names) relative
  symlinks to it.

## Decision Outcome

Chosen option: "Inverted layout". The first implementation used a real `steamuser` and The Witcher 3 then hung or
crashed in about two of three starts (an engine allocator page fault). A bisect on a copy of the prefix, one layout per
run, isolated the cause: with `crossover` as a symlink the game failed; the pre-change layout and the inverted layout
passed 5 of 5. Why a symlinked profile root triggers it was not analysed (path canonicalisation in Wine's file layer is
the suspect). The launcher's `ensure_steamuser()` therefore keeps the real profile and links `steamuser` to it, migrates
older layouts on launch, never deletes data (conflicts go to `<pfx>/gluon-profile-backup/`), and
`ensure_real_shell_dirs()` and `ensure_legacy_user_paths()` keep Documents/AppData real and link Windows XP style names
(`My Documents`, `Application Data`). `ensure_steam_registry()` writes `SteamPath`, `SteamExe` and `InstallPath` on
every launch.

### Consequences

- Good: Steam Cloud resolves its roots, The Witcher 3 starts reliably, Hogwarts Legacy no longer crashes at start-up.
- Bad: launch-time prefix surgery that must stay idempotent and safe; Steam following symlinked roots on upload is
  verified empirically (The Witcher 3 upload succeeded), not documented.

## More Information

Commits `5b882a6`, `00858cc`, `7f91e86`, `0471509`. The full bisect table is in
[diagnoses.md](../../.agents/skills/game-compatibility/references/diagnoses.md#the-witcher-3-start-up-crash-prefix-layout-bisect).
