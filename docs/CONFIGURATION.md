# Configuration

Gluon works without any configuration. These environment variables are for advanced users and for troubleshooting. They
are read by the launcher (`components/launcher/Sources/GluonKit`; run `gluon` without arguments for its built-in usage
text).

## How to set them

Set them as Steam launch options: right-click the game in Steam → **Properties → General → Launch Options**, and prefix
the variables with `/usr/bin/env` before `%command%` (macOS Steam does not parse bare `VAR=val %command%`):

```
/usr/bin/env GLUON_D3D11=dxmt GLUON_LOG=1 %command%
```

When testing from a shell, export them before running the launcher or `scripts/bench.sh`. A variable that is already set
always wins over Gluon's own defaults.

## Variables

An empty `GLUON_*` variable counts as unset, and a switch is on for any value except `0`. Variables of other
software (`WINE*`, `DXMT_*`, `DYLD_*`) are never overridden once set, even when empty.

A backend that cannot run on this installation is replaced by the next one that can (D3D9: `wined3d`; D3D10/11: `dxmt`;
D3D12: `vkd3d`, then `wined3d`), and a value that is not a backend of that Direct3D version gets the default; both print
a `gluon:` notice (in `last-run.log` for a game run, otherwise on stderr). D3DMetal has no 32-bit DLLs, so with
`GLUON_D3D11=d3dmetal` a 32-bit process uses DXMT and a 64-bit one D3DMetal
([ADR 0042](adr/0042-gptk-routing-falls-back-to-dxmt-for-32-bit-processes.md)).

| Variable | Values | Default | Effect |
|---|---|---|---|
| `GLUON_D3D9` | `wined3d`, `dxvk` | `wined3d` | Direct3D 9 backend. `dxvk` needs a Vulkan driver (KosmicKrisp or MoltenVK) in the runtime. |
| `GLUON_D3D11` | `dxmt`, `d3dmetal`, `dxvk`, `wined3d` | `dxmt` | Direct3D 10/11 backend. `d3dmetal` needs GPTK imported and the default "Gluon" variant; `dxvk` needs a Vulkan driver. Quirked games and games detected as DirectX 12 set it to `d3dmetal` automatically: a switch in the game's launch arguments decides first (`-dx12`, `-d3d12` or `-force-d3d12` for D3D12; `-dx11`, `-d3d11` or `-force-d3d11` opt out, and the last switch wins), else file names in the install. |
| `GLUON_D3D12` | `d3dmetal`, `vkd3d`, `wined3d` | `d3dmetal` | Direct3D 12 backend. `d3dmetal` needs GPTK imported and the default "Gluon" variant; `vkd3d` (experimental) needs KosmicKrisp. |
| `GLUON_ARCH` | `rosetta`, `fex` | `rosetta` | x86 translation. `rosetta` runs Wine under `arch -x86_64`; `fex` is planned and not production-ready ([ADR 0005](adr/0005-rosetta-2-for-x86-translation.md)). |
| `GLUON_MSYNC` | `0` | on | `0` disables msync (Mach-semaphore synchronization). Only the default "Gluon" variant has msync; an explicit `WINEMSYNC` wins. |
| `GLUON_LOG` | `1`, `2` | off | Raises Wine logging. By default `WINEDEBUG=-all`; `1` = `err+all`; `2` = `err+all,fixme+all`. |
| `GLUON_LOG_FILE` | path | `$GLUON_APP_SUPPORT/last-run.log` | Where `waitforexitandrun` writes the launcher's notices, then the game's output (default `~/Library/Application Support/gluon/last-run.log`). |
| `GLUON_NO_QUIRKS` | `1` | off | Disables per-game quirks, automatic DirectX 12 detection and the lower DirectX option (below). |
| `GLUON_NO_OVERLAY_SHIM` | `1` | off | Keeps Gluon's Steam overlay shim out of the game; Valve's overlay itself still loads. Without it the overlay loader loads the shim in the game's process whenever Steam passes its overlay libraries, unless `GLUON_OVERLAY_SHIM` names another one. |
| `GLUON_OVERLAY_GLFIX` | `0` | on | `0` drops `libgluon_overlay_glfix.dylib`, the fix that keeps the Steam overlay fast on OpenGL (Direct3D 9) games. |
| `GLUON_GPTK_DIR` | path | auto | Where to look for the imported Game Porting Toolkit (default search: `lib/gptk` in the runtime, then `gptk` in `$GLUON_APP_SUPPORT`, by default `~/Library/Application Support/gluon`). Also the destination of `scripts/import-gptk.sh`. |
| `GLUON_STEAM_PATH` | path | `~/Library/Application Support/Steam` | Steam folder written into the prefix registry (`HKCU\Software\Valve\Steam`). |
| `GLUON_STEAM_SUPPORT` | path | `~/Library/Application Support/Steam` | Overrides the Steam Application Support folder used by `libgluon_enabler.dylib` and `Gluon.app` / `gluon-setup` (`Paths.steamSupport`) for `compatibilitytools.d` and manifest lookup. |
| `GLUON_STEAM_STATUS_FILE` | path | `<app support>/steam-status.jsonl` | JSONL file where `libgluon_enabler.dylib` (per-feature state and Steam build id) and `lsteamclient` (missing Steamworks interfaces) append status records read by `Gluon.app`. |
| `GLUON_ENABLER_ANCHORS_DIR` | path | `<app support>/anchors` | Folder containing per-build `<build>.json` structural anchor files for `libgluon_enabler.dylib`. |
| `GLUON_ENABLER_DISABLE` | comma list | off | Disables specific enabler features (`compat_enable`, `oslist_override`, `compat_webui`, `webpatch`, `spawn_filter`, `terminate_fallback`, `ceg_extract`, `ceg_servicecall`), recording them as `skipped`. |
| `GLUON_ENABLER_LOG` | `1` or path | off | Enables verbose `gluon: enabler:` diagnostics on stderr (and appends to the given file path when set to a path). |
| `GLUON_APP_SUPPORT` | path | `~/Library/Application Support/gluon` | Folder with `settings.json`, `last-run.log` default, and `steam-status.jsonl` default (also used by `Gluon.app` for its state, backups, GPTK, and the legacycompat files fetched from Valve). Handy for tests and scratch runs. |
| `GLUON_DRY_RUN` | `1` | off | Prints the final environment, command, cwd and prefix actions without running or changing anything (used by the tests and `smoke.sh`). |
| `MTL_HUD_ENABLED` | `1` | off | Not a Gluon variable: Apple's Metal performance HUD, useful on Metal-rendered titles (DXMT, D3DMetal). |
| `WINEDEBUG` | Wine syntax | from `GLUON_LOG` | An explicit `WINEDEBUG` always wins over `GLUON_LOG`. |

Other variables the launcher honors when already set: `WINEMSYNC`, `GLUON_OVERLAY_SHIM`, `DXMT_SHADER_CACHE_PATH`
(default `~/Library/Caches/gluon/dxmt/<appid>`) and `DXMT_LOG_LEVEL` (default `error`).

Variables the launcher sets for GStreamer, the media backend of games' movies ([ADR 0046](adr/0046-ship-gstreamer-media-backend.md)),
and overrides when set, so a GStreamer installed on the Mac is never used: `GST_PLUGIN_SYSTEM_PATH_1_0` (the runtime's
`lib/gstreamer-1.0`) and `GST_REGISTRY_1_0` (`gstreamer-1.0/registry.bin` in the game's compatibility data, or in
`~/Library/Caches/gluon` outside Steam). `GST_DEBUG` and `GST_PLUGIN_PATH_1_0` stay yours, for debugging.

## Examples

```
/usr/bin/env GLUON_LOG=1 %command%                      # collect a log to attach to a bug report
/usr/bin/env GLUON_NO_QUIRKS=1 %command%                # check whether a per-game fix is causing a problem
/usr/bin/env GLUON_D3D11=d3dmetal %command%             # force D3DMetal for a Direct3D 11 game (needs GPTK)
/usr/bin/env GLUON_MSYNC=0 MTL_HUD_ENABLED=1 %command%  # compare without msync, with Apple's HUD
```

## Settings in Gluon.app

The Settings window has an **In games** section with four toggles. They are saved to
`~/Library/Application Support/gluon/settings.json` (or `$GLUON_APP_SUPPORT/settings.json`) and the launcher reads that
file on every game start, as **defaults**. An environment variable (for example a Steam launch option) always wins over
the file.

| Toggle in the app | `settings.json` key | When off / on it behaves like | Overridden by |
|---|---|---|---|
| Steam overlay in games | `overlayShim` (default `true`) | `false` = `GLUON_NO_OVERLAY_SHIM=1` | `GLUON_NO_OVERLAY_SHIM` |
| Faster multithreading (recommended) | `msync` (default `true`) | `false` = `GLUON_MSYNC=0` | `GLUON_MSYNC`, `WINEMSYNC` |
| Save detailed logs for bug reports | `verboseLogging` (default `false`) | `true` = `GLUON_LOG=1` | `GLUON_LOG`, `WINEDEBUG` |
| Show performance HUD | `performanceHud` (default `false`) | `true` = `MTL_HUD_ENABLED=1` (Apple's Metal Performance HUD) | `MTL_HUD_ENABLED` |

Missing file, invalid JSON, unknown keys and values that are not `true`/`false` are ignored. Changes apply the next time
a game starts; Steam does not need to restart. The launcher unit tests (`components/launcher/Tests`) cover them. The
same window has **Show logs in Finder**, **Restore Steam** and **Uninstall Gluon**.

## Lower DirectX for a game

Many games ship more than one Direct3D path (for example DirectX 9 and 10) and start on the highest. When the launcher
starts a game it looks in the game's executable for the Direct3D DLL names (`d3d9`, `d3d10`, `d3d10_1`, `d3d10core`,
`d3d11`) and saves what it found in `~/Library/Application Support/gluon/games/<appid>.json` (or
`$GLUON_APP_SUPPORT/games/<appid>.json`), with the user's choice and the state of the suggestion below. Gluon.app also
writes that file. Detection reads the executable again only when its path or modification time changes.

| Key | Meaning |
|---|---|
| `directX` | The Direct3D generations the executable names, for example `[9, 10]`. |
| `exe`, `exeMtime` | The executable the list was read from, and its modification time. |
| `useLowerDirectX` | The user's choice: start the game on the generation below its highest. Default `false`. |
| `suggestionPending` | The launcher saw the game close early; Gluon.app offers the lower path. |
| `suggestionDismissed` | The user answered "Not now"; the game is not offered again. |

A game that lists more than one generation gets **Use DirectX 9 for this game** (naming the lower generation) on its
card on Gluon.app's Home screen. When `useLowerDirectX` is on, the launcher hides the highest generation's DLLs
(`d3d10,d3d10_1,d3d10core=d` for DirectX 10, `d3d11=d` for DirectX 11) in `WINEDLLOVERRIDES` and the game falls back to
the next path by itself; the launcher prints a `gluon: lower DirectX chosen ...` line. An exported `WINEDLLOVERRIDES`
still wins, and so does turning the option off. Without the option nothing is hidden. Changes apply the next time the
game starts.

A game that closes early looks like a failed start. "Early" is within 30 seconds of starting (`earlyExitSeconds`), and
"failed" is a non-zero exit status or an `Unhandled page fault` / `Unhandled exception` line in the last 64 KiB of
`last-run.log`. The launcher then records `suggestionPending` and opens Gluon.app in the background, which comes to the
front and offers the lower path in a dialog, never a notification: "<Game> closed early. It also supports DirectX 9."
It makes no offer when the launcher itself knows another cause for the failure (Valve's `Steam.dll` could not be
placed, or D3D12 detection routed the game), because the lower path would not help. The dialog says how to switch back:
on the Home screen, in the game's card, turn off **Use DirectX 9 for this game**, which stays there whatever the
answer. [ADR 0048](adr/0048-directx-fallback-for-multi-api-games.md) has the reasoning.

## Valve's legacycompat files

Games with Steam DRM load Valve's `Steam.dll` and check Valve's `steamclient.dll`, which macOS Steam does not have
([ADR 0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md),
[ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)). Setup downloads Valve's
`bins_misc_ubuntu12` client package (about 28 MB) from `https://client-update.steamstatic.com/`, checks its size and
SHA-256 against Valve's manifest and keeps `Steam.dll`, `steamclient.dll`, `steamclient64.dll` and `SteamService.exe`
in `~/Library/Application Support/gluon/legacycompat` (with `package.json`, the package it came from). The enabler runs
`SteamService.exe` from there for Steam's CEG steps ([ADR 0055](adr/0055-run-steams-ceg-steps-like-steam-for-linux.md));
nothing copies it.
`./scripts/fetch-legacycompat.sh` does this alone; Gluon.app does it as its first install step.

The launcher copies `Steam.dll` to the root of the Steam library that holds the game (the folder that contains
`steamapps`, from `STEAM_COMPAT_INSTALL_PATH`) when no file of that name is there, and writes one
`<sha256>\t<path>` line per file it wrote to `legacycompat-placements.txt` in the same app-support folder. Uninstall
deletes only the recorded files whose content still has the recorded hash; a file that changed is left and forgotten,
and one that cannot be deleted stays in the record and is reported. A placement that fails (a read-only library, a
volume that is gone) is a `gluon:` notice in `last-run.log` and the game starts anyway.

At every start the launcher also makes `drive_c/Program Files (x86)/Steam` of the prefix hold copies of the fetched
`steamclient.dll` and `steamclient64.dll` and nothing the fetch no longer holds. They are not recorded: the prefix is
Gluon's own. The same failure rule applies; a bitness whose DLL is not there gets `lsteamclient.dll` in `ActiveProcess`.

## Backends at a glance

See the backends and variant differences in [ARCHITECTURE.md](ARCHITECTURE.md) and the reasoning in
[ADR 0006](adr/0006-graphics-backend-per-direct3d-api.md). In short: Direct3D 12 → D3DMetal, 10/11 → DXMT, 9 → wined3d;
the Wine 11 variant cannot use D3DMetal.
