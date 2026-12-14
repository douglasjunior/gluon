# 0048 — Lower DirectX path for games that ship more than one

- Status: Amended by [0057](0057-downloaded-runtimes-and-per-game-variant.md)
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
2. **Detection without a registry.** When the launcher starts a game (`waitforexitandrun`), it looks in the game
   executable for the names of the Direct3D DLLs: `d3d9`, `d3d10`, `d3d10_1`, `d3d10core` and `d3d11`
   (`DirectXDetector`, `components/launcher/Sources/GluonKit/Detection/DirectXDetector.swift`; the names and the
   generation each belongs to are in `DirectXVersion`). A PE file keeps every DLL it can load as text, in the import
   table, in the delay-load table and in the string literals given to `LoadLibrary` (ANSI or UTF-16), so the scan
   looks for `<name>.dll` tokens in the file's bytes instead of walking the headers; it works the same on executables
   with an unusual layout. A game that names more than one generation is recorded as having more than one Direct3D
   path. Unlike `D3D12Detector`, which only looks at file names, this reads the executable, so it runs again only when
   the exe path or its modification time changed. It is skipped under `GLUON_NO_QUIRKS=1`, like the D3D12 detection.
3. **Per-game state.** `settings.json` (`GluonSettings`) is global, and the only other per-app data is the D3D12 scan
   cache under `~/Library/Caches/gluon/d3d12/<appid>.json`, which may be deleted at any time. A per-game file is added
   in the app-support folder (`games/<appid>.json`); `GameState` in `GluonKit` is the one reader and writer, for the
   launcher and for Gluon.app. It holds the detected generations (with the executable
   and its modification time they were read from), the user's choice (`useLowerDirectX`), a pending suggestion and a
   dismissed flag. The user's choice and the dismissal are preferences, so they live in app support, not in the cache;
   uninstalling Gluon removes the folder with the rest of Gluon's own files. Files are replaced whole, and both programs
   reload before changing their own fields; a launch and a click at the same instant could still lose one write,
   which costs a rescan or a repeated click.
4. **Option in Gluon.app.** Each game card on Home offers "Use DirectX 9 for this game" (naming the generation below
   the preferred one), shown only for games whose `GameState` lists more than one path. The launcher reads the choice
   on every start; an exported `WINEDLLOVERRIDES` still wins, as environment variables do for `GluonSettings`.
5. **Mechanism.** The launcher hides the preferred API's DLLs, which makes the game fall back by itself without game
   specific flags such as `-dx9`. On BioShock (app 7670) run through Steam, `WINEDLLOVERRIDES=d3d10,d3d10_1,d3d10core=d`
   made the game start in D3D9: the intro video played and rendering was smooth. `EnvBuilder` replaces the backend's
   own entries for those DLLs with the hiding entry where it composes `WINEDLLOVERRIDES` (`LowerDirectX`), so the
   result does not depend on which of two entries for one DLL Wine honors, and prints a `gluon:` line. The DLLs to hide
   are the generation's `DirectXVersion.dllNames`: for a D3D11 game `d3d11`, for D3D10 the `d3d10*` set above, and for
   a game with all three generations the choice hides D3D11 only, so it falls back to D3D10. It has to be validated per
   API pair and per game family before it is relied on: a game may use `d3d11` for other purposes (video, a launcher,
   UI), and hiding it then breaks the game instead of falling back.
6. **Suggestion after a failed run.** `waitforexitandrun` already waits for the game, so the launcher knows the exit
   status, the run time and the log (`last-run.log`). When a game with a lower path exits early (a deliberately short
   time, so a crash during play never triggers it) with a non-zero status or a Wine crash line near the end of the log
   (thresholds: [CONFIGURATION.md](../CONFIGURATION.md#lower-directx-for-a-game)), while using the higher API and
   without the lower one chosen, dismissed or already offered, and with no other cause the launcher itself knows (a
   failed `Steam.dll` placement, [0039](0039-valve-legacycompat-files-fetched-from-valve.md), or D3D12 detection routing
   the game), it records a pending suggestion in `GameState` and runs `open -g` on Gluon.app. The launcher finds the app
   from its own runtime path (`Gluon.app/Contents/Resources/runtime`); a runtime outside an app, such as a development
   build, only records the suggestion and logs that. This happens only after the game exits, never during gameplay, so
   fullscreen and input are untouched. The launcher is a bare command-line binary with no bundle, so the offer comes
   from Gluon.app. Gluon.app reads the pending suggestions when it starts, when it comes to the front and when `open -g`
   reopens it while it runs, activates itself so the window is in front, and shows a dialog, never a macOS notification:
   "<Game> closed early. It also supports DirectX 9." with "Use DirectX 9" and "Not now". The text does not name the
   generation the game failed on, because the failure is only known to be early, not to be DirectX's. A notification can
   be hidden by Focus or Do Not Disturb, and one the user dismisses or misses is gone; the dialog waits in the window
   until answered or until the app runs again. The dialog also says how to undo the choice: on the Home screen, in the
   game's card, the switch "Use DirectX 9 for this game", which stays available whatever the answer. The game name is
   the one in Steam's appmanifest, else the executable's name. "Not now" is stored in `GameState` and the game is not
   suggested again. Each offer is shown once per run of the app and queues behind any dialog already open.
7. **No URL scheme.** `components/app/Resources/Info.plist` declares none; the pending suggestion is read from
   `GameState`, so the launcher needs nothing beyond `open -g`. A `gluon://` URL carrying the app id is an optional
   later refinement, not required.

Poor-performance suggestions, from frame-time statistics the overlay shim could collect at present time, are a possible
later stage and are not part of this decision.

### Consequences

- Good: no per-game list; the default is unchanged; a user with a failing multi-API game gets a one-click workaround;
  the launcher never interrupts play.
- Bad: detection by DLL names can list a path the game does not really use; a failure-time heuristic can miss a failure
  or suggest on an unrelated crash; hiding a DLL can break games that need it for other work; a new per-game state file
  is added; an offer made while Gluon.app is closed waits for the next time it opens.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md) (backends, per-game quirks), [CONFIGURATION.md](../CONFIGURATION.md)
(`games/<appid>.json`, `WINEDLLOVERRIDES`), [0006](0006-graphics-backend-per-direct3d-api.md),
[0012](0012-per-game-quirks-and-automatic-d3d12-detection.md).
