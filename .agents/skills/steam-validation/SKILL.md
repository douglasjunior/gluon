---
name: steam-validation
description: Commands an agent uses to carry out Gluon's validation procedure inside the real macOS Steam client - snapshot, quitting and starting Steam with the enabler, launching a game by app id, reading status and logs, opening the overlay, measuring FPS and restoring Steam. Use when a change needs evidence from Steam (enabler, lsteamclient, overlay, launcher behavior, rendering or FPS) or when a Steam test left Steam in a different state.
---

# Steam validation

The rules and the leftover-process check are owned by the spec,
["Validating through Steam"](../../../docs/STEAM-INTEGRATION-SPEC.md#validating-through-steam); manual steps for people
are in [BUILDING.md](../../../docs/BUILDING.md) ("Testing in Steam"). AGENTS.md requires asking the user before touching
`Steam.app` or anything outside the repository, and forbids debuggers on Steam or games. Ask first, record what is
pending in STATUS.md ("User actions"), then run the steps below.

Paths: `STEAM_DIR="$HOME/Library/Application Support/Steam"`,
`STEAM="$STEAM_DIR/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"`, Gluon's files in
`~/Library/Application Support/gluon/`.

Define this in the same shell call as any command below that reaches Steam, because Steam inherits the environment of
the shell that opens it and its minidumps carry it, secrets included:
`clean_env() { env -i HOME="$HOME" USER="$USER" LOGNAME="$LOGNAME" PATH="$PATH" TMPDIR="$TMPDIR" "$@"; }`

## Steps

1. **Snapshot** what the spec lists (`config.vdf`'s `CompatToolMapping`, `compatibilitytools.d/`,
   `Steam.app/Contents/Info.plist`, `~/Library/Application Support/gluon/`), plus
   `codesign -dv /Applications/Steam.app` and any launch options you will add.
2. **Quit Steam:** `clean_env "$STEAM" -shutdown`, then wait until `pgrep -x steam_osx` prints nothing.
3. **Start Steam with the enabler.** Installed mode: the user runs `clean_env ./scripts/install-steam.sh` (AGENTS.md, STATUS.md
   "User actions"). Try-out mode does what `SteamSetup.launchCompat` does: tool link and anchors in place, then
   `clean_env open -n /Applications/Steam.app --env DYLD_INSERT_LIBRARIES=<repo>/dist/tool/lib/libgluon_enabler.dylib`. It only
   works when `steam_osx` is not signed with the Hardened Runtime (`canTryOut`).
4. **Check the enabler:** the status file gets a `start` record and one line per feature (spec, "Status file"). All
   `ok`, or `webpatch` `pending` when Steam served its UI from cache.
5. **Launch a game:** `clean_env "$STEAM" steam://rungameid/<appid>`. Make sure the game is mapped to Gluon first (Properties,
   Compatibility). Then check the enabler did not reach the game: `ps eww -p <pid>` shows no `libgluon_enabler.dylib`.
6. **Logs:** `~/Library/Application Support/gluon/last-run.log` (game and launcher output; add
   `/usr/bin/env GLUON_LOG=1 %command%` for Wine errors) and `$STEAM_DIR/logs/`.
7. **Overlay:** bring the process that owns the game window to the front (the spec says which), press Shift+Tab
   (`osascript -e 'tell application "System Events" to key code 48 using shift down'`), screenshot with
   `screencapture -x <file>.png`. `last-run.log` shows `gluon: overlay: active=1 (input blocked)`. Close it the same
   way before quitting the game.
8. **FPS:** follow the method in [PERFORMANCE.md](../../../docs/PERFORMANCE.md) (Metal HUD log for Metal titles,
   wined3d's `+fps` channel for D3D9/OpenGL), passed as `/usr/bin/env ... %command%` launch options. For overlay changes
   compare against `overlayShim: false` in `settings.json`; a series that keeps falling is a regression, a flat
   plateau is not.
9. **Clean up:** quit the game, end leftovers until the spec's `ps` check prints nothing, remove the launch options
   you added (edit `localconfig.vdf` only while Steam is shut down), quit Steam.
10. **Restore and compare** with the snapshot. `gluon-setup uninstall` also clears Gluon from
    `CompatToolMapping`; with Steam shut down, copy the snapshot's `config.vdf` back.

## Degradation check

To show that a broken feature degrades instead of breaking Steam, start Steam in try-out mode with
`GLUON_ENABLER_ANCHORS_DIR` set to an empty folder (read in `components/enabler/core/enabler_config.c`): the
`steamclient.dylib` features must report `failed` with `no usable anchor file`, Steam must keep running, and
Gluon.app's Home must show the Steam compatibility notice.

## Pitfalls

- Matching processes by a substring that also matches the launcher (`gluon waitforexitandrun` carries the game path):
  ending the launcher leaves the game running and spoils an A/B run.
- Debugging a game when Steam's mapping was cleared by an uninstall test: restore the mapping first.
- Reporting a standalone run (`gluon`, Wine or `scripts/bench.sh`) as Steam evidence: it is not.
- Taking screenshots while the Mac is locked or the display asleep: `screencapture` saves a black image. Keep the Mac
  unlocked during the run.
- Launching while the account plays on another device: Steam refuses with a `KickingOtherSession` line in
  `~/Library/Application Support/Steam/logs/console_log.txt`. Stop and ask the user; never take the session over.
