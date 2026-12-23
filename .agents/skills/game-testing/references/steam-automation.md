# Steam automation for game tests

Paths: `STEAM_DIR="$HOME/Library/Application Support/Steam"`, the client binary
`$STEAM_DIR/Steam.AppBundle/Steam/Contents/MacOS/steam_osx`, per-user settings
`$STEAM_DIR/userdata/<account id>/config/localconfig.vdf`, tool mapping `$STEAM_DIR/config/config.vdf`. Edit any `.vdf`
only while Steam is shut down (`steam_osx -shutdown`, then wait until `pgrep -x steam_osx` prints nothing); Steam
rewrites them on exit.

## Install and uninstall without the UI

- **Install:** with Steam shut down write `steamapps/appmanifest_<appid>.acf` (`AppState` with `appid`, `Universe 1`,
  `name`, `installdir`, `StateFlags "1026"`, `LastOwner` = the account's SteamID64 from `config/loginusers.vdf`,
  `UserConfig`/`MountedConfig` `language`). The `installdir` and name come from the store or `appinfo.vdf`. Start Steam:
  it downloads. `StateFlags` `4` means fully installed; `content_log.txt` shows progress.
- **Uninstall:** with Steam shut down remove the manifest, `steamapps/common/<installdir>`,
  `steamapps/compatdata/<appid>`, `steamapps/downloading/<appid>` and `steamapps/downloading/state_<appid>_*`.
- **Map to Gluon:** an entry under `CompatToolMapping` in `config.vdf` with `name` `gluon_proton`, `config` `""`,
  `priority` `250`. The default entry `"0"` covers games without one.

## Launch options, EULAs and launch configs

- **Launch options:** `"LaunchOptions"` inside `UserLocalConfigStore/Software/Valve/Steam/apps/<appid>` in
  `localconfig.vdf`, for example `/usr/bin/env GLUON_LOG=1 MTL_HUD_ENABLED=1 MTL_HUD_LOG_ENABLED=1 %command%`.
- **EULAs:** the game's EULA ids are in `appinfo.vdf` (`common/eulas`); an accepted one is a key named after the id with
  its version (or `"0"`) in the same `apps/<appid>` block. Only with the user's permission.
- **Launch configs:** `appinfo.vdf` (binary VDF, `config/launch`) lists them with `executable`, `arguments` and
  `oslist`. `steam://rungameid/<appid>` opens the picker when several apply; `steam://launch/<appid>/Option<N>` runs the
  N-th one shown (1-based). Run either through the steam-validation skill's `clean_env`: a Steam that such a command
  starts inherits the shell's environment, which its minidumps carry.

## Input and screens

Synthetic input needs Accessibility for the app that runs the agent; test it by moving the cursor and reading it back
(`CGEvent(source: nil)!.location`). A small Swift tool posting `CGEvent` mouse and key events to `.cghidEventTap` is
enough (click: mouseMoved, leftMouseDown, leftMouseUp with `mouseEventClickState`; keys by virtual key code: return 36,
esc 53, space 49, tab 48, arrows 123 to 126, W 13, A 0, S 1, D 2; hold a key with separate down and up events). Click
the game window once to focus it before keys. Coordinates are global points; on a Retina display a screenshot's pixels
are twice the points.

- List a process's windows with `CGWindowListCopyWindowInfo` filtered on `kCGWindowOwnerPID` (number, name, bounds,
  on-screen); capture one with `screencapture -x -l <window number>`, a display with `screencapture -x -D <n>`.
- Shift+Tab is key code 48 with the shift flag.

## FPS

Launch with the Metal HUD log on and read `log stream --style compact --predicate 'subsystem == "com.apple.metal.hud"'`
for the measurement window: each `metal-HUD:` line starts with a cumulative frame counter, so frames over elapsed
seconds give the average. D3D9 games on wined3d also print `+fps` lines in `last-run.log` with `WINEDEBUG=+fps`.

## Audio

You cannot hear: ask the user, and measure.

1. Rule out the system path with a minimal WASAPI program (shared mode, event callback, the game's rate) run in a
   scratch prefix with `dist/tool/gluon run` and `GLUON_RUNTIME_ROOT=<repo>/dist/runtimes/<variant>`; it reports
   wakeups and low padding. Clean there and noisy in the game
   means the game's process.
2. Count underruns: in a throwaway build of `dlls/winecoreaudio.drv/coreaudio.c`, count in `ca_render_cb` the callbacks
   where `nframes > held_frames` and print the totals with `write(2, ...)`. That callback runs on a CoreAudio thread,
   not a Wine thread: Wine's debug macros there hang the process.
3. Time the producer: in a throwaway build of `libs/faudio/src/FAudio_platform_win32.c`, time each
   `FAudio_FillAudioClientBuffer` in the audio thread loop and append the numbers to a file. Mixing slower than real
   time points at compute (x87 math under Rosetta was one cause), not at buffer sizes.

Put throwaway builds only into the test runtime, restore the original files afterwards, and never commit them.
