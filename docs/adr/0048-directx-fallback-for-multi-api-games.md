# 0048 — Lower DirectX path for games that ship more than one

- Status: Proposed
- Date: 2026-12-12

## Context and Problem Statement

Many games ship several Direct3D paths (for example D3D9 and D3D10/11) and choose one at start. Gluon maps each API to a
backend ([0006](0006-graphics-backend-per-direct3d-api.md)), so on a given Mac one path can work worse than the other
(a crash, a stall, a rendering fault). Keeping a list of such games by Steam app id does not scale
([0012](0012-per-game-quirks-and-automatic-d3d12-detection.md) already needs upkeep for far fewer cases), and the
default must stay the game's preferred, highest API: making DXMT, wined3d and the other backends correct is the
priority. A DXMT stutter in BioShock's D3D10 path, fixed separately, motivates this; the lower path is a workaround
users can opt into, not a replacement for that work.

## Considered Options

- A per-game registry or quirk table that picks the API.
- Switching automatically and silently when the frame rate is low.
- An in-game message offering the switch.
- Detect games with several Direct3D paths, let the user opt into the lower one per game, and suggest it after a
  failed run.

## Decision Outcome

Chosen option: "Detect, let the user opt in per game, suggest after a failed run". The registry is rejected because it
does not scale; silent switching because "bad" performance is subjective and silent changes confuse; the in-game
message because the only safe in-game channel is Steam's overlay, which Gluon does not own.

1. **Default.** The game runs its preferred (highest) API with no override.
2. **Detection without a registry.** At launch the launcher inspects the game executable: the Direct3D DLL names in its
   PE import table, delay-load table and `LoadLibrary` string literals (`d3d9`, `d3d10`, `d3d10_1`, `d3d10core`,
   `d3d11`), next to what `D3D12Detector` (`components/launcher/Sources/GluonKit/Environment/D3D12Detector.swift`)
   already does for D3D12. A game that names more than one generation is recorded as having more than one Direct3D
   path. Like the D3D12 result, it is derived data and is rescanned when the exe path or mtimes change.
3. **Per-game state.** `settings.json` (`GluonSettings`,
   `components/launcher/Sources/GluonKit/Environment/GluonSettings.swift`) is global, and the only per-app data today
   is the D3D12 scan cache under `~/Library/Caches/gluon/d3d12/<appid>.json`, which may be deleted at any time. A
   per-game file is added in the app-support folder (`~/Library/Application Support/gluon/games/<appid>.json`, a
   `GameState` type in `GluonKit` next to `GluonSettings`, read and written by the launcher and by Gluon.app through
   `GluonCore`, as `GluonSettingsStorage` does for `GluonSettings`). It holds the detected APIs, the user's choice
   (`useLowerDirectX`), a pending suggestion and a dismissed flag. The user's choice and the dismissal are
   preferences, so they live in app support, not in the cache.
4. **Option in Gluon.app.** The game's entry offers "Use DirectX 9 (or the lower API) for this game", shown only for
   games whose `GameState` lists more than one path. The launcher reads the choice on every start; an exported
   environment variable still wins, as for `GluonSettings`.
5. **Mechanism.** The launcher hides the higher API's DLLs, which makes the game fall back by itself without game
   specific flags such as `-dx9`. On BioShock (app 7670) run through Steam, `WINEDLLOVERRIDES=d3d10,d3d10_1,d3d10core=d`
   made the game start in D3D9: the intro video played and rendering was smooth. The override is added where
   `EnvBuilder.applyDllRouting` composes `WINEDLLOVERRIDES`. The generalization is: for a D3D11 game, `d3d11` hidden;
   for D3D10, the `d3d10*` set above. It has to be validated per API pair and per game family before it is offered: a
   game may use `d3d11` for other purposes (video, a launcher, UI), and hiding it then breaks the game instead of
   falling back.
6. **Suggestion after a failed run.** `waitforexitandrun` (`Launcher.runLogged`) already waits for the game, so the
   launcher knows the exit status, the run time and the log (`last-run.log`). It records a pending suggestion in
   `GameState` when a game with a lower path exits within the first seconds (the threshold is a launcher constant, to be
   set from measurements) with a non-zero status or a Wine crash line in the log, while using the higher API and
   without the lower one chosen or dismissed. It then runs `open -g` on Gluon.app. This happens only after the game
   exits, never during gameplay, so fullscreen and input are untouched. The launcher is a bare command-line binary with
   no bundle, so a notification with actions must come from Gluon.app. Gluon.app shows a macOS notification (or a small
   window if notifications are denied): "<Game> closed with an error in DirectX 10. It also supports DirectX 9." with
   "Use DirectX 9" and "Not now". Notification permission is requested once; "Not now" is stored in `GameState` and the
   game is not suggested again.
7. **What is missing in Gluon.app.** `components/app/Resources/Info.plist` declares no URL scheme, no code handles
   `onOpenURL`, and `LaunchCommand` (`components/app/Sources/Gluon/App/LaunchCommand.swift`) only parses developer
   options (`--icon`, `--snapshot`, `--help`). There is no use of `UserNotifications`. The pending suggestion is read
   from `GameState` at app launch and on activation, so the launcher needs nothing beyond `open -g`; a `gluon://` URL
   scheme carrying the app id is an optional later refinement, not required.

Poor-performance suggestions, from frame-time statistics the overlay shim could collect at present time, are a possible
later stage and are not part of this decision.

### Consequences

- Good: no per-game list; the default is unchanged; a user with a failing multi-API game gets a one-click workaround;
  the launcher never interrupts play.
- Bad: detection by DLL names can list a path the game does not really use; a failure-time heuristic can miss a failure
  or suggest on an unrelated crash; hiding a DLL can break games that need it for other work; a new per-game state file
  and the first notification code and permission prompt in Gluon.app are added.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md) (backends, per-game quirks), [CONFIGURATION.md](../CONFIGURATION.md)
(`settings.json`, `WINEDLLOVERRIDES`), [0006](0006-graphics-backend-per-direct3d-api.md),
[0012](0012-per-game-quirks-and-automatic-d3d12-detection.md).
