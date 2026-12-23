# 0077. State is not migrated between versions: an update sets up again

- **Status:** Proposed
- **Date:** 2026-12-22

## Context

Replacing `Gluon.app` changes only the app. The tool in Gluon's app-support folder, the anchor files the enabler reads
and the enabler inside `Steam.app` stay the previous version's until a setup runs, and Home showed a working install.
The files Gluon saves are read by whatever version comes next. Carrying them over, or refreshing some installed parts
and not others, would leave mixes of two versions that nothing tests: an enabler refuses anchor files of another
schema, and changing `Steam.app` needs Steam closed and the user's App Management permission.

## Decision

- Gluon does not migrate state between versions and does not read, convert or repair what another version left. An
  update resets Gluon's records and sets up again.
- `SteamSetup.needsSetupAgain` is the one owner of "installed is what this app carries". It compares the installed
  tool, the anchor files and the enabler in `Steam.app` with the app's tool byte for byte; no version is stored.
  Signing `Steam.app` leaves the copied enabler as it was.
- Home offers the setup in one button, in the mode already chosen. Nothing installed is refreshed before the user
  presses it: the parts go in together, and a running game or Steam may be using the tool.
- A setup over another build's install removes `settings.json` and `games/` before it writes its own. Prefixes, saves,
  downloaded runtimes, the imported Game Porting Toolkit and Steam's configuration are not reset. `app-state.json`,
  which holds the mode and the default choice the setup runs with, is kept.
- The runtime is taken without asking when exactly one is installed, and asked for otherwise.

## Consequences

- Settings-window options and per-game choices (runtime, lower DirectX, dismissed suggestions and tips) are lost on
  an update; the user sets them again.
- Any change to the tool counts, a development rebuild included.
- A try-out still installs the tool at each launch; while a setup is needed, its "Open Steam" runs that setup.
