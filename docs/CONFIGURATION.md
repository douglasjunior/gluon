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
a `gluon:` notice (in `last-run.log` for a game run, otherwise on stderr). What D3DMetal routing does to 32-bit
processes is in [ARCHITECTURE.md](ARCHITECTURE.md#graphics-backends).

| Variable | Values | Default | Effect |
|---|---|---|---|
| `GLUON_D3D9` | `wined3d`, `dxvk` | `wined3d` | Direct3D 9 backend. `dxvk` needs a Vulkan driver (KosmicKrisp or MoltenVK) in the runtime. |
| `GLUON_D3D11` | `dxmt`, `d3dmetal`, `dxvk`, `wined3d` | `dxmt` | Direct3D 10/11 backend. `d3dmetal` needs GPTK imported and the `cx` variant; `dxvk` needs a Vulkan driver. Quirked games and games detected as DirectX 12 set it to `d3dmetal` automatically: a switch in the game's launch arguments decides first (`-dx12`, `-d3d12` or `-force-d3d12` for D3D12; `-dx11`, `-d3d11` or `-force-d3d11` opt out, and the last switch wins), else file names in the install. |
| `GLUON_D3D12` | `d3dmetal`, `vkd3d`, `wined3d` | `d3dmetal` | Direct3D 12 backend. `d3dmetal` needs GPTK imported and the `cx` variant; `vkd3d` (experimental) needs KosmicKrisp. |
| `GLUON_VARIANT` | `cx`, `arm64` | per game | The Wine variant to run on, from `runtimes/<variant>` in `$GLUON_APP_SUPPORT` ([below](#wine-variant-for-a-game)). Case-insensitive; any other value gets a notice and is ignored. |
| `GLUON_RUNTIME_ROOT` | path | unset | Runs on the runtime in this folder (a development build such as `dist/runtimes/arm64`) instead of an installed one; its `share/gluon/variant` names the variant and wins over `GLUON_VARIANT`. A folder without that file stops the launch. |
| `GLUON_MSYNC` | `0` | on | `0` disables msync (Mach-semaphore synchronization). Only the `cx` variant has msync; an explicit `WINEMSYNC` wins. |
| `GLUON_LOG` | `1`, `2` | off | Raises Wine logging. By default `WINEDEBUG=-all`; `1` = `err+all`; `2` = `err+all,fixme+all`. |
| `GLUON_LOG_FILE` | path | `$GLUON_APP_SUPPORT/last-run.log` | Where `waitforexitandrun` (not `runprogram`, which always writes `last-program-<appid>.log`) writes the launcher's notices, then the game's output (default `~/Library/Application Support/gluon/last-run.log`). |
| `GLUON_GAME_DRIVE` | `0` | on | Diagnostic: `0` removes the game drive `S:`, so the game runs from its `Z:\Users\...` path and a path problem can be told from another one ([ADR 0053](adr/0053-game-drive-s-like-proton.md)). |
| `GLUON_NO_QUIRKS` | `1` | off | Disables per-game quirks, automatic DirectX 12 detection and the lower DirectX option (below). |
| `GLUON_NO_OVERLAY_SHIM` | `1` | off | Keeps Gluon's Steam overlay shim out of the game; Valve's overlay itself still loads. Without it the overlay loader loads the shim in the game's process whenever Steam passes its overlay libraries, unless `GLUON_OVERLAY_SHIM` names another one. |
| `GLUON_OVERLAY_GLFIX` | `0` | on | `0` drops `libgluon_overlay_glfix.dylib`, the fix that keeps the Steam overlay fast on OpenGL (Direct3D 9) games. |
| `GLUON_GPTK_DIR` | path | `<app support>/gptk` | Where the imported Game Porting Toolkit lives, for every runtime: where Gluon.app and `scripts/import-gptk.sh` import it to and where the launcher looks for it. |
| `GLUON_STEAM_PATH` | path | `~/Library/Application Support/Steam` | Steam folder written into the prefix registry (`HKCU\Software\Valve\Steam`). |
| `GLUON_STEAM_SUPPORT` | path | `~/Library/Application Support/Steam` | Overrides the Steam Application Support folder used by `libgluon_enabler.dylib` and `Gluon.app` / `gluon-setup` (`Paths.steamSupport`) for `compatibilitytools.d` and manifest lookup. |
| `GLUON_STEAM_STATUS_FILE` | path | `<app support>/steam-status.jsonl` | JSONL file where `libgluon_enabler.dylib` (per-feature state, reference build and whether Steam's build was tested) and `lsteamclient` (missing Steamworks interfaces) append status records read by `Gluon.app`. |
| `GLUON_ENABLER_ANCHORS_DIR` | path | `<app support>/anchors` | Folder of the `<build>.json` structural anchor files of `libgluon_enabler.dylib`, which uses the one with the newest build. |
| `GLUON_ENABLER_DISABLE` | comma list | off | Disables specific enabler features (`compat_enable`, `oslist_override`, `native_build_check`, `compat_webui`, `webpatch`, `spawn_filter`, `terminate_fallback`, `ceg_extract`, `ceg_servicecall`), recording them as `skipped`. |
| `GLUON_ENABLER_LOG` | `1` or path | off | Enables verbose `gluon: enabler:` diagnostics on stderr (and appends to the given file path when set to a path). |
| `GLUON_APP_SUPPORT` | path | `~/Library/Application Support/gluon` | Folder with `settings.json`, `games/`, the installed runtimes (`runtimes/<variant>`), `last-run.log` default, and `steam-status.jsonl` default (also used by `Gluon.app` for its state, backups, GPTK, the legacycompat files fetched from Valve and the cached runtime catalog in `runtime-catalog/`). Handy for tests and scratch runs. |
| `GLUON_RUNTIME_CATALOG` | path | unset | Development, `Gluon.app` only: reads this local runtime catalog instead of the published one. Its signature must be in the same path with `.sig` appended and match the embedded key or `GLUON_RUNTIME_CATALOG_KEY`; it is neither cached nor counted for rollback protection ([BUILDING.md](BUILDING.md#runtime-catalog)). |
| `GLUON_RUNTIME_CATALOG_KEY` | base64 | unset | Development, `Gluon.app` only, with `GLUON_RUNTIME_CATALOG`: the Ed25519 public key (base64 of the raw 32 bytes, as `scripts/sign-catalog.sh keygen` prints it) the local catalog's signature is checked with instead of the embedded one. Ignored without `GLUON_RUNTIME_CATALOG`. |
| `GLUON_APP_TOOL` | path | unset | Development, `Gluon.app` only: the tool folder setup installs instead of `Gluon.app/Contents/Resources/tool`. |
| `GLUON_DRY_RUN` | `1` | off | Prints the runtime and the rule that chose it, the final environment, command, cwd and prefix actions without running or changing anything (used by the tests and `smoke.sh`). |
| `MTL_HUD_ENABLED` | `1` | off | Not a Gluon variable: Apple's Metal performance HUD, useful on Metal-rendered titles (DXMT, D3DMetal). |
| `WINEDEBUG` | Wine syntax | from `GLUON_LOG` | An explicit `WINEDEBUG` always wins over `GLUON_LOG`. |

Other variables the launcher honors when already set: `WINEMSYNC`, `GLUON_OVERLAY_SHIM`, `DXMT_SHADER_CACHE_PATH`
(default `~/Library/Caches/gluon/dxmt/<variant>/<appid>`), `DXMT_LOG_LEVEL` (default `error`) and, on the `arm64`
variant, `FEX_APP_CONFIG_LOCATION` (set only for games whose quirk has FEX options, to
`~/Library/Caches/gluon/fex/<appid>/`, [ADR 0066](adr/0066-per-program-fex-options-from-quirks.md)) and
`LMISXH_AKMOCL_EFLAGS` (default `0`). That last one is FEX-darwin's switch for carrying the extra emulated
EFLAGS bits (PF, AF, DF) across context syncs: WineHQ's ARM64EC thread context holds only NZCV and TF, so with `0` FEX
keeps its own values instead of reloading those bits from the context.

Variables the launcher sets for GStreamer, the media backend of games' movies ([ADR 0046](adr/0046-ship-gstreamer-media-backend.md)),
and overrides when set, so a GStreamer installed on the Mac is never used: `GST_PLUGIN_SYSTEM_PATH_1_0` (the runtime's
`lib/gstreamer-1.0`) and `GST_REGISTRY_1_0` (`gstreamer-1.0/registry.<variant>.bin` in the game's compatibility
data, or in `~/Library/Caches/gluon` outside Steam). `GST_DEBUG` and `GST_PLUGIN_PATH_1_0` stay yours, for debugging.

## Examples

```
/usr/bin/env GLUON_LOG=1 %command%                      # collect a log to attach to a bug report
/usr/bin/env GLUON_NO_QUIRKS=1 %command%                # check whether a per-game fix is causing a problem
/usr/bin/env GLUON_D3D11=d3dmetal %command%             # force D3DMetal for a Direct3D 11 game (needs GPTK)
/usr/bin/env GLUON_MSYNC=0 MTL_HUD_ENABLED=1 %command%  # compare without msync, with Apple's HUD
/usr/bin/env GLUON_VARIANT=arm64 %command%              # try the game on the arm64 variant once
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

The same file holds `defaultVariant` (`cx` or `arm64`), the variant chosen at setup for games without a choice of
their own ([below](#wine-variant-for-a-game)); without it the default is `cx`.

Missing file, invalid JSON, unknown keys, values that are not `true`/`false` and a `defaultVariant` that names no
variant are ignored. Changes apply the next time
a game starts; Steam does not need to restart. The launcher unit tests (`components/launcher/Tests`) cover them. The
same window has **Show logs in Finder**, **Restore Steam** and **Uninstall Gluon**.

## Lower DirectX for a game

Many games ship more than one Direct3D path (for example DirectX 9 and 10) and start on the highest. When the launcher
starts a game it looks in the game's executable for the Direct3D DLL names (`d3d9`, `d3d10`, `d3d10_1`, `d3d10core`,
`d3d11`) and saves what it found in `~/Library/Application Support/gluon/games/<appid>.json` (or
`$GLUON_APP_SUPPORT/games/<appid>.json`), with the user's choices and the state of the suggestions below. Gluon.app also
writes that file. Detection reads the executable again only when its path or modification time changes.

| Key | Meaning |
|---|---|
| `directX` | The Direct3D generations the executable names, for example `[9, 10]`. |
| `exe`, `exeMtime` | The executable the list was read from, and its modification time. |
| `useLowerDirectX` | The user's choice: start the game on the generation below its highest. Default `false`. |
| `variant` | The user's Wine variant for the game (`"cx"` or `"arm64"`); absent follows the default. |
| `pendingRuntime` | `{"variant": "cx", "reason": "needsD3D12"}`: the runtime that is missing and made the launcher stop, and why (`variantChosen`, `needsD3D12` or `needsD3DMetal`); Gluon.app offers its download. A request with another variant or reason is dropped. |
| `requirement` | What the game's last start required of its runtime, written by the launcher: `none`, `direct3D12` (its launch arguments ask for Direct3D 12) or `d3dMetal` (`GLUON_D3D11=d3dmetal`, from a quirk or you). Default `none`. |
| `usesD3DMetal` | Whether that start was routed to D3DMetal, which Direct3D 12 files in the install do while requiring nothing. Absent until a start records it. |
| `launchOptionsVariant` | The runtime that start ran on when its launch options chose it (`GLUON_VARIANT`, `GLUON_RUNTIME_ROOT`, or `GLUON_NO_QUIRKS` changing the pick), else absent. Gluon.app, programs opened from Home and Steam's install scripts go by these three. |
| `pendingSuggestion` | The remedy the launcher recorded after the game closed early, for Gluon.app to offer: `"lowerDirectX:9"` (a generation) or `"variant:arm64"`. Absent when none waits. |
| `dismissedSuggestions` | The suggestions the user answered "Not now" to, sorted, such as `["variant:arm64"]`; none is made again. |

A game that lists more than one generation gets **Use DirectX 9 for this game** (naming the lower generation) on its
card on Gluon.app's Home screen. When `useLowerDirectX` is on, the launcher hides the highest generation's DLLs
(`d3d10,d3d10_1,d3d10core=d` for DirectX 10, `d3d11=d` for DirectX 11) in `WINEDLLOVERRIDES` and the game falls back to
the next path by itself; the launcher prints a `gluon: lower DirectX chosen ...` line. An exported `WINEDLLOVERRIDES`
still wins, and so does turning the option off. Without the option nothing is hidden. Changes apply the next time the
game starts.

A game that closes early looks like a failed start. "Early" is within 30 seconds of starting (`earlyExitSeconds`), and
"failed" is a non-zero exit status or an `Unhandled page fault` / `Unhandled exception` line in the last 64 KiB of
`last-run.log`. The launcher then records one `pendingSuggestion` and opens Gluon.app in the background, which comes to
the front and offers it in a dialog, never a notification. It suggests nothing when the launcher itself knows another
cause for the failure (Valve's `Steam.dll` could not be placed), when a suggestion already waits, or when the user
declined the candidate. The candidates, in order: the lower path ("Try <Game> with DirectX 9?", "It closed early. It
also supports DirectX 9.") when the game has one and is not on it; else the other Wine variant ("Try <Game> with ARM
native (FEX)?", "It closed right after starting."), unless the run's variant came from `GLUON_RUNTIME_ROOT`,
`GLUON_VARIANT` or the user's choice for the game, this macOS cannot run it, or the executable names no Direct3D
generation. The other variant must also give the game what it requires (`requirement`), so a Direct3D 12 game or one
set to D3DMetal is not offered `arm64`. A run whose launch arguments ask for Direct3D 12 skips the lower path; a game
set to D3DMetal by its quirk or by you, such as The Witcher 3, keeps it. The launcher decides on the game's file as it
is when the game ends, so an answer given in Gluon.app during the run counts. Accepting the variant is the **Runs
with** choice on Home. The dialog says how to switch back, in the game's card, whatever the answer.
[ADR 0048](adr/0048-directx-fallback-for-multi-api-games.md) has the reasoning.

## Wine variant for a game

Each game runs on one Wine variant: `cx` (CodeWeavers' Wine under Rosetta 2, with msync and D3DMetal) or `arm64`
(WineHQ Wine for ARM64EC with FEX, no D3DMetal). The launcher takes the first of these that is set
([ADR 0057](adr/0057-downloaded-runtimes-and-per-game-variant.md)):

1. `GLUON_RUNTIME_ROOT`, a runtime folder, whose `share/gluon/variant` names the variant;
2. `GLUON_VARIANT`;
3. `variant` in the game's `games/<appid>.json`, the choice made in Gluon.app;
4. the game's quirk, where it names a runtime
   ([`Quirks.table`](../components/launcher/Sources/GluonKit/Environment/Quirks.swift)), unless `GLUON_NO_QUIRKS=1`;
5. `defaultVariant` in `settings.json`;
6. `cx`.

Rules 4 to 6 are suggestions. One that names a runtime without what the game requires is replaced by the first runtime
that has it (today `cx`), and the dry run and the launcher's notices name that ("the game's need for Direct3D 12, in
place of <rule>", or "for D3DMetal"). A run requires a Direct3D 12 backend when its launch arguments ask for it (`-dx12`
and the like, below); Direct3D 12 file names in the install route it to D3DMetal on `cx` but require nothing, since such
a game may also run DX11; on `arm64` it keeps that runtime's own backends. It requires D3DMetal itself when
`GLUON_D3D11` already names `d3dmetal` (a quirk, or you). Rules 1 to 3 are your word and are never replaced, so a
Direct3D 12 game you put on `arm64` runs there without D3DMetal. When no runtime that has what the game requires runs on
this macOS, the launch stops with a `gluon:` line saying so.

The launcher then runs on `runtimes/<variant>` in `$GLUON_APP_SUPPORT`. When that runtime is not installed, the launch
stops with a `gluon:` line on stderr, the launcher records `pendingRuntime` in the game's file and opens Gluon.app,
which offers the download; the next launch that finds its runtime clears `pendingRuntime`. The record names why:
`variantChosen` (a rule above chose the runtime; Home shows a card), `needsD3D12` or `needsD3DMetal` (the game requires
what only that runtime has; Gluon.app asks in a dialog, "<Game> uses DirectX 12" or "<Game> runs with Apple's
D3DMetal", and **Not now** clears the record, so the next launch asks again).

While a game runs, the launcher holds a shared lock on `runtimes/<variant>/.gluon-in-use`. Gluon.app does not update or
remove a runtime a game runs on: it says to close the game first. A game started while Gluon.app replaces its runtime
stops with a `gluon:` line saying so.

The `arm64` variant needs macOS 26 or later ([ADR 0056](adr/0056-native-arm64-variant-with-fex.md)); `cx` needs macOS 15.
On an older macOS the launcher skips a quirk or `defaultVariant` that names `arm64`, and a launch that asks for it
explicitly (rules 1 to 3) stops with a `gluon:` line naming the macOS it needs.

| Key in `games/<appid>.json` | Meaning |
|---|---|
| `variant` | The user's choice of variant for the game; absent follows the quirk and `defaultVariant`. |
| `pendingRuntime` | The variant whose runtime the last launch did not find; Gluon.app offers to download it. |
| `requirement` | What the game required of its runtime at its last start. |

The game's prefix, `compatdata/<appid>/pfx`, always belongs to the variant that runs, so Steam Cloud keeps finding
saves there. Its `.gluon-variant` file names its variant; `cx` is the base variant, so a prefix without the file is
`cx`'s. A new prefix is made as `pfx.new` with that file and then renamed to `pfx`. When the game starts on another
variant, the launcher marks the incoming prefix (`pfx.<new variant>`, or a new one) with `.gluon-carry-from` naming the
old variant, renames `pfx` to `pfx.<old variant>` and the incoming prefix to `pfx`. Once Wine has made its profile, it
moves `Documents`, `Saved Games`, `AppData/Local` and `AppData/Roaming` from the old prefix's profile into the new one,
keeping the newer of two copies of a file and the other in `pfx/gluon-profile-backup`, and removes the mark. A launch
that stops before that leaves the mark, and the next launch moves the saves. Anything else the game keeps in the prefix
(registry, `ProgramData`) stays with the old prefix.

## Open another program in a game's Windows

On each game's card, Home lists the programs installed in that game's Wine prefix (**Other programs**), plus "Other
program..." for any executable. Choosing one runs `gluon runprogram <host path> [args...]` on the runtime, variant and
settings the game uses ([ADR 0069](adr/0069-open-another-program-in-a-games-windows.md)). Use it for a launcher whose
settings are out of reach when Steam starts it with the game (the Rockstar Games Launcher).

- The list is the `.lnk` shortcuts of the Start menu (all users and each real profile), then of the Desktop, except
  uninstallers (names starting with `Uninstall`). A game that never ran has no prefix and no entry.
- Wine's own shell opens it (`start.exe /unix`), so a shortcut's target, arguments and working directory apply as on
  Windows. The launcher stays, holding the runtime against updates, until the prefix's `wineserver` has ended.
- The output is in `~/Library/Application Support/gluon/last-program-<appid>.log` (one file per game, replaced by each
  of its programs); the game's `last-run.log` is untouched. A program records nothing about the game and has no Steam
  overlay or bridge. One program is open per game at a time.
- `gluon runprogram` exits with 69 when the program did not open, and with 0 otherwise; Gluon.app then shows the last
  lines and the log. The program's own exit status is not reported.
- Steam need not be running. The game may be running. A program opens only in the Windows the game left, on the same
  runtime: after the game's runtime changes, start the game from Steam once first.
- The game's launch options do not reach a program; it takes the routing of the game's last start (`requirement`,
  `usesD3DMetal`). When those options put the game on another runtime than Gluon picks (`GLUON_VARIANT`,
  `GLUON_NO_QUIRKS`), Home says so: remove them and start the game once, or choose that runtime under **Runs with**.

## Reset a game's Windows

**Reset this game's Windows** on a game's card in Home starts the game's Wine prefix over
([ADR 0070](adr/0070-reset-a-games-windows-to-the-trash.md)). It asks first, and only shows for a game that has a
prefix.

- It moves `compatdata/<appid>/pfx`, the other runtime's parked `pfx.<variant>` and a half-made `pfx.new` to the Trash;
  nothing is deleted. The next start from Steam builds the prefix again, as on the first run, and Steam Cloud brings the
  saves back for games that use it.
- It is refused while a Wine server runs in the prefix or a program opened from Home has not ended: close the game and
  its programs first.
- It keeps the rest of Steam's data folder, the game's install folder, `games/<appid>.json` (runtime choice, DirectX
  choice) and Gluon's caches.

## Per-game tips

A game can have tips: what the user has to do themselves for it to work, which Gluon cannot do for them (GTA V:
keep the game in windowed mode, because in fullscreen the picture goes black). They are data in `Quirks.table`
(`tips`: an id and the English text), explained in [ADR 0071](adr/0071-per-game-tips-for-what-the-user-must-do.md).

- When the game starts through Steam, the launcher records the tips the user has not dismissed in `games/<appid>.json`
  (`pendingTips`) and opens Gluon.app in the background; the game starts at once, whatever Gluon.app does.
- Gluon.app shows them in a sheet. "Got it, don't show again" dismisses them (`dismissedTips`, by id, so a tip added
  later is shown); closing the sheet keeps them pending. A game with tips has a "Show tips" button on its card in Home,
  which opens a dialog with all of them, dismissed or not.
- `GLUON_NO_QUIRKS=1` records no tips. Translations are the tip's English text in `pt-BR.lproj/Localizable.strings`.

## Valve's legacycompat files

Games with Steam DRM load Valve's `Steam.dll` and check Valve's `steamclient.dll`, which macOS Steam does not have
([ADR 0039](adr/0039-valve-legacycompat-files-fetched-from-valve.md),
[ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)). Setup downloads Valve's
`bins_misc_ubuntu12` client package (about 28 MB) from `https://client-update.steamstatic.com/`, checks its size and
SHA-256 against Valve's manifest and keeps `Steam.dll`, `steamclient.dll`, `steamclient64.dll`, `SteamService.exe` and
`iscriptevaluator.exe` in `~/Library/Application Support/gluon/legacycompat` (with `package.json`, the package it came
from). The enabler runs `SteamService.exe` from there for Steam's CEG steps
([ADR 0055](adr/0055-run-steams-ceg-steps-like-steam-for-linux.md)); nothing copies it. The launcher runs
`iscriptevaluator.exe` from there when Steam asks for its own, which macOS Steam does not ship
([ADR 0072](adr/0072-run-steams-install-script-evaluator-from-gluons-copy.md)). `./scripts/fetch-legacycompat.sh` does
this alone; Gluon.app does it as its first install step.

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
the `arm64` runtime cannot use D3DMetal or run Direct3D 12 yet.
