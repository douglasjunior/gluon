# Validation procedure

## Validating through Steam

Games are tested only through Steam (`steam_osx steam://rungameid/<appid>`), never by running the launcher directly,
because the overlay and Steamworks need the client.

- **A clean environment:** a shell command that starts Steam itself (`steam_osx`, `open`) runs through
  `env -i HOME="$HOME" USER="$USER" LOGNAME="$LOGNAME" PATH="$PATH" TMPDIR="$TMPDIR"`, because Steam inherits the
  shell's environment and its minidumps carry it, secrets included. `Gluon.app` and `gluon-setup` pass Steam only the
  user's session and the `GLUON_*` variables the enabler and the launcher read (`AppEnvKey.readInSteam`).

- **No leftovers:** before a run, between games and after it, end every game and Wine process (`Z:\...\*.exe`, anything
  under `steamapps/common/`, `gluon`, `gluon_bridge.exe`, `wineserver`, `C:\windows\*`). Leftover instances of a game
  make the next run of it misbehave; an overlay that activates but draws nothing was traced to four leftover instances.
  This must print nothing:

  ```bash
  ps -axo pid,command | grep -Ei 'wineserver|C:\\windows|Z:\\|steamapps/common/|gluon/(tool/gluon|runtimes/[a-z0-9]+/bin/wine)|gluon_bridge\.exe' | grep -v grep
  ```

- **The right window:** to send Shift+Tab, bring the process that owns the game window to the front (the Wine process
  `Z:\...\<game>.exe`), not the launcher-side process under `steamapps/common`.
- **Leave Steam as found:** snapshot `config.vdf` (its `CompatToolMapping`), `compatibilitytools.d/`,
  `Steam.app/Contents/Info.plist` and `~/Library/Application Support/gluon/` first, and restore them afterwards.
  `gluon-setup uninstall` also clears Gluon from `CompatToolMapping`, so restore it after an uninstall
  test.
