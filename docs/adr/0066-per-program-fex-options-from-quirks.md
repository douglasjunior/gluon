# 0066 — Per-program FEX options come from the quirk table

- Status: Proposed
- Date: 2026-12-20

## Context and Problem Statement

On the `arm64` variant FEX translates every x86 program of a game, and some games need a FEX option that others must not
get. GTA V Legacy (Steam 271590) ran its gameplay at 1 fps: its main thread spent about 0.8 s of CPU per frame, the GPU
was mostly idle and no wait was long. With FEX's self-modifying-code tracking off (`SMCChecks` `none`) the same scene
ran at 36 to 57 fps. The same option set for the whole launch broke the Rockstar Games Launcher that GTA V starts first:
its Social Club pages run in Chromium, whose JIT writes code, and the launcher then reported "The Rockstar Games
Services are unavailable" (code 133). An environment variable reaches every process of the launch, so it cannot carry
an option for one program.

## Considered Options

- A `FEX_*` variable from a quirk's `env`, for the whole launch.
- FEX app configs shipped in the runtime and found through FEX's portable mode.
- FEX app configs written by the launcher from a quirk field, in a folder of the game's own that
  `FEX_APP_CONFIG_LOCATION` names.

## Decision Outcome

Chosen option: "FEX app configs written by the launcher from a quirk field", because FEX already reads an app config
per program (`AppConfig/<program>.json` in its config folder), so an option set there reaches only the program it names.
A game fix stays data in `Quirks.table`, next to the game's other fixes, and needs no runtime release. Portable mode
would move every other FEX path of the runtime too, and a file per program in the runtime would hold game fixes outside
the table.

`AppQuirk.fexConfig` maps a program's file name to FEX options. On the `arm64` variant, unless `GLUON_NO_QUIRKS=1` or
the user exported `FEX_APP_CONFIG_LOCATION`, `Quirks.applyFexConfig` writes them to
`~/Library/Caches/gluon/fex/<appid>/AppConfig/<program>.json` on every launch and sets `FEX_APP_CONFIG_LOCATION` to the
Z:\ form of that folder.

### Consequences

- Good: an option reaches one program of one game, and the table is the one place game fixes live.
- Good: the files are rewritten at every launch, and a file the table no longer names is removed, so the folder holds
  what the table says and a cleared cache or a changed quirk needs no migration.
- Bad: for those games FEX no longer reads the user's own FEX config folder (`~/.config/fex-emu`), since the variable
  replaces that folder; exporting `FEX_APP_CONFIG_LOCATION` restores the user's choice.
- Bad: an option that only removes a check (`SMCChecks` `none`) trusts the game not to need it; such an entry needs the
  game's evidence in GAMES.md.

## More Information

- [0012](0012-per-game-quirks-and-automatic-d3d12-detection.md): the quirk table.
- [0056](0056-native-arm64-variant-with-fex.md): the `arm64` variant and FEX.
- FEX's config layers: `Source/Common/Config.cpp` (`LoadConfig`, `GetConfigDirectory`) in FEX-Emu.
