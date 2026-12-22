---
name: game-testing
description: How an agent tests and measures Windows games through the macOS Steam client with little help from the user - installing and uninstalling games without the Steam UI, launch options and EULAs, launching a specific launch config, clicking and typing into Steam and game windows, screenshots on several displays, FPS, audio checks, a test runtime with unmerged fixes, and leaving Steam as found. Use when running a test round on one or more games, benchmarking a game, checking gameplay, input, audio or the overlay in a game, or when a game install, launch or click does not happen.
---

# Game testing

The rules (Steam only, no debuggers, ask before touching anything outside the repository) are in AGENTS.md; the
validation procedure and the leftover-process check are in
[STEAM-INTEGRATION-SPEC.md, "Validating through Steam"](../../../docs/STEAM-INTEGRATION-SPEC.md#validating-through-steam);
the FPS method is in [PERFORMANCE.md](../../../docs/PERFORMANCE.md); results go in [GAMES.md](../../../docs/GAMES.md).
The commands and file formats below are in [references/steam-automation.md](references/steam-automation.md).

## Before the first game

1. Snapshot Steam as the spec says, plus `localconfig.vdf` and `appmanifest_*.acf` list, and check free disk space.
2. Ask the user for what only they can grant, once, before they leave:
   - macOS Accessibility for the Claude app (System Settings, Privacy & Security, Accessibility), so synthetic clicks and
     keys reach Steam and Wine windows. Check it yourself; never assume it is on.
   - Permission to accept the EULAs of the games on the list, and how many games may be installed at once.
3. Start Steam with the enabler (try-out mode, with the steam-validation skill's `clean_env` command, which keeps your
   shell's environment out of Steam and its minidumps) after syncing the anchors from the runtime; a Steam started without it
   answers "Invalid platform" to installs and has no Compatibility tab. Confirm every feature is `ok` in
   `steam-status.jsonl`.

## Per game

1. Map the game to Gluon, set the launch options for logs and FPS, write the EULA keys, then install by writing its
   app manifest while Steam is shut down; the install is done when the manifest's state says fully installed.
2. Read the game's launch configs from `appinfo.vdf`; a game with several opens a picker, so launch the config you want
   by number or click Play in the picker.
3. After launch, wait, list the game's windows, screenshot every display and look at the Dock (games may open
   minimized). No game process and no window means it died: read `last-run.log`.
4. Measure, with the Steam overlay on: reaches the menu, starts a new game, keyboard and mouse move the character,
   rendering, audio, FPS on the menu and in gameplay, Shift+Tab opens the overlay and closing it gives input back to the
   game, Cloud when the game uses it, and the spec's leftover check prints nothing after quitting.
5. Ask the user to listen when audio is in doubt; you cannot hear. Measure it too (see the reference).
6. Before calling missing Steam Cloud uploads a bug, check that the game really syncs: PCGamingWiki's "Save game cloud
   syncing" row and the game's `ufs` config in `appinfo.vdf`. Some games enable Cloud and never sync, on Windows too.
   Steam's `logs/cloud_log.txt` shows each sync and upload for the app id.
7. Fix with one pull request per game (AGENTS.md); validate the fix in Steam on a runtime that has it.

## Test runtime with unmerged fixes

Merge the fix branches into a local integration branch in its own worktree, build there, and copy that `dist/runtimes/<variant>` over
the main checkout's (which `gluon-setup install` links into `runtimes/<variant>` of Gluon's data folder), keeping main's
copy to restore at the end. A change to the tool is copied the same way from `dist/tool`. Wine's
build tree records an absolute `--prefix`: never build from a copy of another checkout's `build/`, or `make install`
overwrites that checkout's runtime (check `grep ^prefix build/wine-cx/Makefile`).

## Closing

Uninstall every game you installed, remove the mappings, launch options and EULA keys you added (edit only what you
added: Steam rewrites other keys, so do not copy old files back), remove files Gluon placed for the tests, restore the
runtime, compare with the snapshot, and leave Steam as it was (running or not).

## Pitfalls

- Clicks land nowhere without Accessibility, and `computer-use` cannot drive Steam Helper or Wine windows; do not route
  around that with AppleScript.
- Coordinates are global points on the main display; they change when displays are added or removed. Re-take a
  screenshot after any display change.
- A pending launch-option picker or EULA dialog blocks later launches of that game until Steam restarts.
- `GLUON_MSYNC=0` as a launch option fails when Steam's install-script step already started an msync wineserver; use
  the `settings.json` toggle for A/B runs.
- Killing by a pattern that matches the launcher (`gluon waitforexitandrun`) leaves the game running.
- Screenshots of a locked Mac are black; keep it unlocked and awake for the whole round.
