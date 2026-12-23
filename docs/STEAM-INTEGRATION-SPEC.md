# Steam integration specification

What Gluon's Steam integration must do on the macOS Steam client, the facts about Steam it relies on, and how each fact
was measured. The decision to own this code is [ADR 0025](adr/0025-own-steam-integration.md); the components are the
enabler ([ADR 0028](adr/0028-own-enabler.md)), the `lsteamclient` patches
([ADR 0026](adr/0026-own-lsteamclient-patches.md)) and the overlay shim ([ADR 0027](adr/0027-own-overlay-shim.md)).

Facts were measured on Steam client build 1794536281 (public stable, bootstrapper 6.1), Apple Silicon, macOS 27, on
2026-12-06, with Gluon registered as `compatibilitytools.d/gluon_proton`
([ADR 0013](adr/0013-internal-tool-id-gluon-proton.md)). Titles used: Guacamelee! (275390, OpenGL), Little Nightmares
(424840, D3D11), The Witcher 3 (292030, D3D12) and Hogwarts Legacy (990080, D3D12 with HDR).

## Steam processes

Measured with `ps` and `lsof` while Steam ran:

| Process | Enabler | Role |
|---|---|---|
| `steam_osx` (inside `Steam.AppBundle`) | Yes | The client; loads `steamclient.dylib`, `steamui.dylib`, `steamservice.dylib`. |
| `Steam Helper` without `--type=` | Yes | The main CEF process; opens the `steamui/*.js` files from disk. |
| `Steam Helper --type=...` | No | CEF subprocesses (GPU, utility, renderer); the enabler does nothing in them. |
| `ipcserver` | No | Standalone IPC helper. |
| `gluon`, Wine and the game | Must not inherit it | Started by Steam through the compatibility tool. |

The client writes its version to its logs at every start (`Client version: 1797911173` in `logs/compat_log.txt`,
measured on builds 1794536281, 1797451042 and 1797911173). Gluon reads it only to fill in a problem report.

## Environment Steam passes to `gluon`

Captured from the `gluon waitforexitandrun` process Steam started for 275390. The launcher's use of each variable is
described in [CONFIGURATION.md](CONFIGURATION.md) and [ARCHITECTURE.md](ARCHITECTURE.md).

| Variable | Value | Used for |
|---|---|---|
| `STEAM_COMPAT_CLIENT_INSTALL_PATH` | `.../Steam.AppBundle/Steam/Contents/MacOS` | Finding `steamclient.dylib` |
| `STEAM_DYLD_INSERT_LIBRARIES` | `steamloader.dylib` and `gameoverlayrenderer.dylib` | The overlay libraries the overlay loader loads into the game's process |
| `STEAM_COMPAT_DATA_PATH` | `.../steamapps/compatdata/<appid>` | The Wine prefix (`<path>/pfx`) |
| `STEAM_COMPAT_APP_ID`, `SteamAppId`, `SteamGameId` | `<appid>` | The game being launched |
| `STEAM_COMPAT_INSTALL_PATH` | `.../steamapps/common/<game>` | The game folder (D3D12 detection) and the Steam library that holds it (game drive `S:`, `Steam.dll`; `GameLibrary`) |
| `STEAM_COMPAT_TOOL_PATHS`, `STEAM_EXTRA_COMPAT_TOOLS_PATHS` | `compatibilitytools.d` paths | Steam's compatibility-tool contract |
| `Steam3Master`, `SteamUser`, `SteamClientLaunch`, `SteamEnv` | Client connection data | Steamworks inside the game |
| `DYLD_FALLBACK_LIBRARY_PATH` | Game, Steam client and system folders | The launcher prepends Gluon's own libraries |
| `DYLD_INSERT_LIBRARIES` | Absent | Must never reach `gluon` or Wine |

Launch options: Steam on macOS does not run `VAR=value %command%` through a shell; it tries to execute `VAR=value` and
fails with `AppError_46` / OS Error 260 ("Failed to spawn process" in `console_log.txt`). `/usr/bin/env VAR=value
%command%` works, so the enabler does not wrap launches.

## Enabler

### What the Steam UI needs

The compatibility UI in the `steamui` scripts uses the `CompatManager` WebUI service, not the older
`SteamClient.Apps.SpecifyCompatTool` (measured by searching all 271 JS files of build 1794536281). It calls:

- `CompatManager.GetCompatTools#1`: request `{1: appid}`; response `{1: tools[], 2: aliases[], 3:
  selected_tool_identifier, 4: default_tool_identifier}`; a tool is `{1: name, 2: display_name, 3: is_default, 4:
  is_active, 5: is_legacy, 6: is_incompatible}`, an alias `{1: alias, 2: display_name, 3: current_tool_name}`.
  The selected tool is empty for a game on the default, and the field must be sent even then: the picker compares
  it with `===` and shows nothing when it is missing.
- `CompatManager.SpecifyCompatTool#1`: request `{1: appid, 2: tool_name}`; empty response.
- `CompatManager.NotifyStateChanged#1`: an empty notification the UI expects after a mapping changes.

The four UI gates (two `#AppProperties_CompatibilityPage` sites, `#Settings_Page_Compatibility` and
`#Settings_SteamPlay_SteamPlay`) call a function that returns `PLATFORM == "linux"`, so on macOS they hide the Steam
Play UI unless the script is patched.

### Features

Each feature exists because disabling it broke something users need; the evidence is in [Ablation runs](#ablation-runs)
or in the section the feature links to:

1. **`compat_enable`**: keep Steam Play enabled. `steamclient.dylib` starts with its compatibility flag off on macOS and
   loads local compatibility tools only when the host is Linux.
2. **`oslist_override`**: let Windows-only games install and launch when mapped to a compatibility tool, instead of
   "Available for Windows". Requests for `macos` are answered as `windows` when Steam has no override of its own.
3. **`native_build_check`**: count a game as native only when its Mac build supports the running macOS, so a game
   whose Mac build is 32-bit only runs through the default compatibility tool, as a Windows-only game does
   ([Mac builds that cannot run](#mac-builds-that-cannot-run),
   [0064](adr/0064-mac-builds-that-cannot-run-do-not-count-as-native.md)).
4. **`compat_webui`**: serve `GetCompatTools` and `SpecifyCompatTool` and emit `NotifyStateChanged` after a change.
   Tools are reported as neither legacy nor incompatible.
5. **`webpatch`**: in the main `Steam Helper`, serve an in-memory patched copy of the `steamui` scripts that hold the
   compatibility gates, never changing files on disk
   ([0065](adr/0065-find-steamui-scripts-by-content.md)). Steam names its UI scripts by the hash of their content and
   moves code between them, so every `.js` file under `steamui/` is read and the anchors are searched for in its text.
   A gate is `(0,<mod>.<fn>)()` or a call `<fn>()` of a function the script imports. The feature is `ok` once every
   anchor was patched, `failed` as soon as a script holds an anchor that no script has patched yet with no gate before any of its
   occurrences (a later `ok` replaces it, since Steam opens the scripts in any order), and stays `pending` when Steam serves its UI from the cache and never opens the scripts.
6. **`spawn_filter`**: remove the enabler from `DYLD_INSERT_LIBRARIES` and `STEAM_DYLD_INSERT_LIBRARIES` in every child
   process, keeping other libraries, so games and Wine never load it.
7. **`terminate_fallback`**: when Steam's Stop cannot end a game started through Gluon (it is not an app bundle), send
   `SIGTERM` to it, and only to processes under the Gluon runtime or the game's install folder.
8. **`ceg_extract`**: give Steam's CEG download job the executable's DRM GUIDs, which macOS Steam never reads, and
   the request flags of a compatibility-tool launch, as Steam for Linux does
   ([CEG](#ceg-custom-executable-generation), [0055](adr/0055-run-steams-ceg-steps-like-steam-for-linux.md)).
9. **`ceg_servicecall`**: in `steamservice.dylib`, run the service calls Valve's server makes into a Windows module
   during a CEG download through `steamservice.exe /runfunc`, as Steam for Linux does, instead of macOS Steam's stub
   ([CEG](#ceg-custom-executable-generation)).

Out of scope, measured unnecessary ([Ablation runs](#ablation-runs)): hooks on Steam's tool lookup, Windows-only
lookup and local redirects, desktop shortcut and icon hooks, and the focus-stealing workaround. Also out of scope,
without a measurement: non-Steam `.exe` shortcuts and extra WebUI routes.

### Mac builds that cannot run

Measured statically on build 1797451042 (`steamclient.dylib` and `steamui.dylib`, arm64) and in `compat_log.txt`:

- With app `0` mapped to Gluon and a game left on the default, `CCompatManager::GetCompatToolForApp` offers the global
  tool only to apps in the set the invalid-platform tracking keeps (`CCompatManager::UpdateInvalidPlatformTracking`,
  and `CCompatManager::YldRebuildInvalidPlatformTracking` when it rebuilds the set): apps Steam's platform check says
  do not run natively. That check reads the platform's `oslist` and `osarch` and passes an app whose `common/oslist`
  or one of whose depots names the platform, and whose `common/osarch` matches. Its third argument chooses the
  platform: set, the host's, and only those two tracking functions set it; clear (the app state, which gates the
  launch), the platform of the app's compatibility tool when it has one, through `GetOSListOverrideForApp`.
- Steam's state of an app (`IClientAppManager` app state, the library's `is_invalid_os_type`) marks it as unable to
  run when its `common/oslist` names `macos`, `OSTypesAreCompatible(GetOSType(), -82)` holds (-82 is macOS 10.15, so
  the running macOS is 10.15 or later), and the build check, called with the app's info and -82, finds neither
  `macos64` nor `macosapplesilicon` in its `common/osextended`. The library then shows the 32-bit notice that links to
  Valve's Catalina FAQ. The platform check does not look at `osextended`.
- So Half-Life 2 (220) and its episodes (340, 380, 420), Portal (400), Portal 2 (620), Left 4 Dead 2 (550) and
  Counter-Strike: Source (240), whose `osextended` is empty and whose `oslist` names `macos`, and Garry's Mod (4000),
  whose `oslist` is `windows,linux` but which has a `macos` depot and launch entry, pass the platform check (appinfo
  read from api.steamcmd.net on 2026-12-19). Steam runs their Mac build and logs `Tool 0 "" is unknown` instead of
  `Command prefix for tool 0`; games without a Mac build (PAYDAY 2, 218620; Deep Rock Galactic, 548430) run through
  Gluon.
- Measured in Steam with `native_build_check` disabled: Left 4 Dead 2 left on the default ran its Mac build
  (`Tool 0 "" is unknown`); with it, Gluon (`Command prefix for tool 0`).
- Opening a game's Compatibility tab and leaving it on the default writes a `CompatToolMapping` entry whose `"name"` is
  empty (`"name" ""`) in `config.vdf`; Steam treats it as no tool of the game's own, so the game follows the global
  default (`Command prefix for tool 0` in `compat_log.txt`). Forcing a tool writes that tool's name.
- A `config.vdf` can have no `CompatToolMapping` block at all (seen on a user's Mac on 2026-12-22, where Gluon was being
  set up); setup then creates it in `InstallConfigStore/Software/Valve/Steam` (`SteamCompatMap`).
- Steam creates a game's Wine prefix (`compatdata/<appid>/pfx`) only when it runs the game through a compatibility
  tool, so with `native_build_check` the games above get one the way Windows-only games do, and a game whose Mac build
  runs gets none.

### CEG (Custom Executable Generation)

A CEG game ships its executable with holes that Steam fills with a binary built for the user's license when the game
starts. Measured on build 1794536281 with Just Cause 2 (app 8190) and Sniper Elite V2 (app 63380), whose depot
manifests mark the executable with file flag 128 (CustomExecutable), against Valve's Linux client of the same build
(`steamclient.so` and `steamservice.so` of package `bins_ubuntu12`):

- The launch enters the `UpdatingDRM` task, and `steamui` calls `IClientAppManager::RequestCustomBinaries`, which starts
  a `CClientDRMDownloadJob`. Nothing in that path checks the platform or the compatibility tool.
- **GUIDs.** The job first reads three DRM GUIDs (drm, split, merge) from the executable, on a worker thread. Steam for
  Linux runs `<compatibility tool command> <steam>/legacycompat/steamservice.exe /extractguids <exe>` with `SteamGameId`
  set, reads the GUIDs from `<exe>.guids` and deletes the file; it succeeds when the drm and split GUIDs are not zero.
  The macOS step is a stub that logs `RequestCustomBinary: "<path>" <appid> ExtractDRMGuids failed <errno>`; with the
  GUIDs left zero the job finishes as `OnDRMDownloadJobFinish: <appid> (OK)` without a request.
- **Request flags.** The job's constructor sets its download flags to `0x8c` when `Plat_IsSteamOS()` and to `0xa`
  otherwise; Steam adds `0x10` for a launch. With `0xa` Valve answers `RemoteCallFailed` (55), with `0x8c` `Pending`
  (22), and the job waits up to 180 s for a second answer.
- **Service call.** While the request is pending, Valve's server sends a service module (`LoadClientServiceCall`, a
  Windows DLL) and calls a function in it (`IssueClientServiceCall: <call> <crc> <function> …`), flagged for the
  compatibility tool. `CWorkItemFunctionCall::ThreadProcess` in `steamservice` sends such a call to a separate path
  instead of `CClientModuleManagerBase::CallFunction`. In `steamservice.so` that path writes
  `legacycompat/servicecall_<crc>.dll` and `servicecall_<call>.in`, runs
  `steamservice.exe /runfunc <crc> <function> <call> <capacity>` under the compatibility tool and returns the bytes of
  `servicecall_<call>.out` (an empty file is no output; more than the capacity is result 15; a failed run is 13). In
  `steamservice.dylib` it returns 0, Steam asserts `eCallResult != k_ECallResultNone`, and the job ends with 55.
  `CallFunction` loads Mach-O modules only.
- `steamservice.exe` opens `legacycompat\servicecall_*` relative to its working folder, and looks for `steam.exe` next
  to itself or in `%ProgramFiles(x86)%\Steam` (it logs `Failed to find Steam executable` otherwise and goes on). Its
  module reopens directories by file id, among them the Steam install folder from
  `HKLM\Software\Valve\Steam\InstallPath`; with that folder on `Z:\`, Wine's search for the file id walks the whole
  disk unless the Wine patch below resolves it.
- Steam does not write these log lines to its log files on macOS.

`ceg_extract` hooks the GUID stub. It runs `<Gluon runtime>/gluon run <app support>/legacycompat/SteamService.exe
/extractguids <exe>` with `SteamAppId`, `SteamGameId`, `STEAM_COMPAT_DATA_PATH` (the game's `compatdata` prefix) and
`STEAM_COMPAT_INSTALL_PATH` (the executable's folder), reads and deletes `<exe>.guids`, writes the GUIDs into the job
and replaces the native flags with the compatibility-tool ones. When the run fails or writes no usable GUIDs, it calls
the stub, so the job ends as it does without Gluon.

`ceg_servicecall` hooks three functions of `steamservice.dylib`: `ThreadProcess` clears the compatibility-tool flag of
a queued call so it reaches `CallFunction`; `AddModule` writes a Windows (`MZ`) module to
`<app support>/legacycompat/servicecall_<crc>.dll`; `CallFunction` runs a call into such a module as `steamservice.exe
/runfunc` in the prefix of the game whose CEG job runs, from the app-support folder, and returns the output through
Steam's own allocator. A module Steam does not have gets Steam's own "not loaded" result, after which the server sends
it. Every other module keeps Steam's path.

Both features start `gluon run` through `ceg_run.c`, which sets those four variables on top of the Steam client's own
environment and no other per-game one. The launcher finds the game's library from `STEAM_COMPAT_INSTALL_PATH` alone, so
a CEG step keeps the game drive and `steamservice.exe` names the game through `S:`, as the game itself does
([0053](adr/0053-game-drive-s-like-proton.md)).

Both features' locations and offsets are in the anchor file (`ceg_extract`, `ceg_servicecall`), each confirmed by an
instruction; Gluon's Wine resolves file ids on macOS with `fsgetpath()` instead of searching the tree, which below `Z:\`
would walk the whole disk and its private folders (`patches/wine-cx/file-id-fsgetpath.patch`).

### Install script evaluator

Before a game starts (task `ProcessingInstallScript`), Steam writes `legacycompat/evaluatorscript_<app>.vdf` in its
program folder (`Steam.AppBundle/Steam/Contents/MacOS`, the launcher's working folder) with one numbered step per
install script of the game and its redistributables, and logs `Running install script evaluator for AppID <app>, <n>
step(s)` followed by `<tool> run <steam>/legacycompat/iscriptevaluator.exe 'legacycompat\evaluatorscript_<app>.vdf'`.
The environment is the game's (`STEAM_COMPAT_*`). Steam deletes the script afterwards and logs `Standalone evaluator
returned error code` when the run fails; the macOS client has no `iscriptevaluator.exe`. Valve's evaluator starts
`legacycompat\SteamService.exe` (relative to its working folder) for each "Run Process" step. The launcher runs Gluon's
fetched copy of both from Gluon's app-support folder
([0072](adr/0072-run-steams-install-script-evaluator-from-gluons-copy.md)).

### Anchors

Everything that depends on the Steam build lives in `components/enabler/anchors/<build>.json`, never in C code: the
strings and scan windows that locate functions, the instruction constants the locators verify, the values no
instruction shows, message ids and sizes, and the `steamui` anchors. Values that
instructions show (the compatibility manager's enabled flag, the request layout of the WebUI dispatcher, the tool
vector, mapping and tool entry layout, the CEG
job's offsets) are read from the code and are not in the file
([ADR 0058](adr/0058-steam-build-identified-by-steamclient-uuid.md)).

The enabler uses one file, the reference: the one with the highest `steam_build` in its anchors folder, the newest
Steam build Gluon was tested on. It uses it for whatever `steamclient.dylib` runs, and the locators search that binary
([ADR 0075](adr/0075-try-the-newest-tested-steam-build-on-any-steam.md)). The file records the arm64 `LC_UUID` of the
`steamclient.dylib` it was tested on as `steamclient_uuid`; a binary with another UUID is an untested build, and
nothing more. The enabler reads the UUID from `Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib` at start, and
from the mapped image once Steam loads it.

- A file is accepted only if every key is present and every value is in range; offsets and sizes that index a buffer are
  checked against that buffer when the file loads.
- Values the locators can confirm in the binary are confirmed at startup; a mismatch fails that feature.
- Values that cannot be confirmed from code (C++ layouts of Steam's types) are kept in a separate `unverified_layout`
  section so their status is visible.
- A locator that finds nothing, or ambiguous evidence, fails its feature and the features that depend on it
  (`compat_webui` on `compat_enable`, `native_build_check` on `oslist_override`); no other feature depends on the
  Compatibility page's `compat_webui` or `webpatch`.
- Without any usable file, every hook into `steamclient.dylib`, `ceg_servicecall` and `webpatch` report `no usable
  anchor file`; `spawn_filter` still runs.

Producing the file for a new Steam build: [ANCHOR-MAINTENANCE.md](ANCHOR-MAINTENANCE.md).

### Crash loop on an untested build

A reference that does not fit can crash Steam at every start. On an untested build `steam_osx` therefore keeps a
record in `steam-crash-guard`, in the app support folder:

- In its constructor, before it can start a helper, it judges the last attempt and decides from the `steamclient.dylib`
  on disk. The decision holds for that whole start, also for `steam_helper`, which reads the record. Should Steam
  replace the file before it is loaded, the next start judges the new build.
- When it hooks the loaded `steamclient.dylib`, it records the attempt: its pid and start time, the UUID it judged, the
  reference and the enabler's own `LC_UUID`. A `steam_osx` that exits before that, such as one that restarts or hands a
  URL to the running client, records none.

The rules:

- An attempt crashed only when `/private/tmp/dumps` holds a minidump of Steam's crash handler with an exception stream
  and the attempt's pid and start time, written within 300 seconds of that start. A failed assertion writes a dump
  without the stream. A crash outside the window, a signal from outside and a power cut count for nothing, and so does
  a missing or unreadable folder or dump.
- After two crashed attempts in a row, `steam_osx` installs no `steamclient.dylib` or `steamservice.dylib` hooks,
  `steam_helper` installs no `webpatch`, and each of those features is `failed` with that reason. The spawn filter
  stays. An attempt that did not crash resets the count.
- Another `steamclient.dylib`, reference or enabler starts over, as does deleting `steam-crash-guard`. A tested build
  records nothing.
- A second `steam_osx` started while the recorded one runs hooks as usual and leaves the record.

The folder is writable by everyone: the enabler reads only the user's own regular files there, follows no links and
bounds what it reads.

### Status file

The enabler and `lsteamclient` report to a JSON Lines file that `Gluon.app` reads to warn the user when a Steam update
breaks something. Path: `GLUON_STEAM_STATUS_FILE`, else `$GLUON_APP_SUPPORT/steam-status.jsonl`, else
`~/Library/Application Support/gluon/steam-status.jsonl`.

```json
{"source":"enabler","event":"start","process":"steam_osx","reference_build":"<id>","tested":true,"steamclient_uuid":"<uuid>","time":"<ISO-8601 UTC>"}
{"source":"enabler","event":"feature","feature":"<name>","state":"ok","reference_build":"<id>","tested":true,"detail":"<short>","time":"..."}
{"source":"lsteamclient","event":"missing_interface","interface":"<name>","appid":"<id>","time":"..."}
```

- `process` is `steam_osx` or `steam_helper`; `feature` is one of the feature names above; `state` is `ok`, `pending`,
  `failed` or `skipped` (disabled with `GLUON_ENABLER_DISABLE`).
- `reference_build` is the reference's `steam_build` (empty without a usable anchor file) and `tested` says whether
  the running `steamclient.dylib` is the binary it was tested on; `steamclient_uuid` names the running one (empty when
  it cannot be read, and `tested` is then `null`). The lines written once Steam loads the library describe the mapped image.
- `pending` means "not decided yet" and is never shown as a failure; `failed` is written only when the failure is
  established.
- Lines are appended; the file is truncated only when it grows past a size limit. A reader takes the state of each
  feature after the latest `steam_osx` start, so missing-interface lines from a game still running across a Steam
  restart are kept.
- `Gluon.app` shows a notice only for `failed` features and missing interfaces: on an untested build it says that Steam
  is newer than the versions this Gluon knows and that Gluon needs to be updated.

## `lsteamclient`

Gluon builds Proton's `lsteamclient` at a pinned commit (`sbom.cdx.json`) with its own patch series, one behavior per
patch; each patch says what it changes and why, and [patches/lsteamclient/README.md](../patches/lsteamclient/README.md)
explains how to rebase it. The facts about the macOS client that the series relies on:

- `steamclient.dylib` does not export `Steam_IsKnownInterface` or `Steam_NotifyMissingInterface`.
- 64-bit games load `steamclient64.dll`.
- Games and their DRM open and check the DLL that `ActiveProcess\SteamClientDll` (32-bit) and `SteamClientDll64`
  name, so it is Valve's real file, with lsteamclient running behind it
  ([ADR 0040](adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)).
- macOS has no X11 keysym table for Steam Input's keycode conversion.
- The client exports `SteamNetworkingSocketsSerialized` versions 001 to 005, while Proton (checked on
  `experimental_10.0`, `experimental_11.0` and `bleeding-edge` on 2026-12-06) wraps only 002 and 003. Version 005 has 11
  vtable slots: 0 to 7 match 003, then `GetSTUNServer`, `AllowDirectConnectToPeer` and `BeginAsyncRequestFakeIP`
  (measured on the x86_64 slice with `lldb` and `strings`).
- On macOS Steam does not inject its overlay into the game, with or without Steamworks: it passes the libraries as
  `STEAM_DYLD_INSERT_LIBRARIES` and leaves loading them to the compatibility tool (see "Overlay loading"). Only
  `GameOverlayActivated_t` (callback 331), which `lsteamclient` forwards to the shim, reports when the overlay opens.
- A game asking for an interface version `lsteamclient` does not wrap is reported once per process on stderr
  (`gluon: steam: missing interface <name> (appid <id>)`) and as a status-file line, ignoring write errors so the game
  is never affected.

## Overlay loading

Proton (checked on commit `164e0ccd`) does nothing special for the overlay: Steam on Linux puts `gameoverlayrenderer.so`
in `LD_PRELOAD`, Proton's `proton` script copies its environment (`self.env = dict(os.environ)`) and every Wine process,
wineserver included, runs with it, so a game without Steamworks has the overlay. The macOS equivalent differs in what
macOS requires: Steam passes the libraries as `STEAM_DYLD_INSERT_LIBRARIES`, a name dyld ignores, so the tool decides
which process gets them (`/usr/bin/arch` and `/usr/bin/env`, which start Wine, are SIP-protected and drop `DYLD_*`
anyway), and Gluon loads them with `dlopen`, not through dyld's insertion, because the shim applies the overlay's
`__interpose` entries itself and leaves the system libraries alone. The overlay belongs in the game's programs only:
Wine's own programs (`wineserver`, `services.exe`, `explorer.exe`, `conhost.exe`, `winedbg.exe`, `cmd.exe`, ...) never
render the game.

1. The launcher, when Steam passes overlay libraries and `lib/libgluon_overlay_loader.dylib` exists, sets
   `GLUON_GAME_DYLD_INSERT_LIBRARIES` to the loader's path, `GLUON_OVERLAY_SHIM` to the shim and appends the GL fix to
   `STEAM_DYLD_INSERT_LIBRARIES` ([CONFIGURATION.md](CONFIGURATION.md) has the opt-outs). Nothing sets
   `DYLD_INSERT_LIBRARIES` for Wine.
2. `gluon_bridge.exe`, just before it starts the game, sets two Windows variables: `__CX_UNIX_DYLD_INSERT_LIBRARIES`,
   the value of `GLUON_GAME_DYLD_INSERT_LIBRARIES`, and `__CX_UNIX_GLUON_GAME_DIRECTORY`, the Windows form (Wine's
   `wine_get_dos_file_name`) of `STEAM_COMPAT_INSTALL_PATH`, the game's install directory that Steam passes. Wine's
   process creation (`dlls/ntdll/unix/process.c` of the pinned source, "Promote specially prefixed PE variables into the
   Unix environment") turns them into `DYLD_INSERT_LIBRARIES` and `GLUON_GAME_DIRECTORY` for the processes it starts
   from there on: the game and what the game starts. `wineserver`, `wineboot`, `services.exe` and the other helpers
   start earlier or from elsewhere and never get them. The bridge sets neither when `STEAM_COMPAT_INSTALL_PATH` is
   missing or cannot be converted, and says so on stderr (`gluon_bridge:`). The release runtime's entitlements allow
   the variable ([ADR 0023](adr/0023-developer-id-signed-and-notarized.md)). The `run` and `runinprefix` verbs do not
   use the bridge and get no overlay, and neither does `runprogram`, which is not a Steam verb: Gluon.app starts it
   to open another program in a game's prefix ([ADR 0069](adr/0069-open-another-program-in-a-games-windows.md)).
3. In each process that inherits the insertion, the loader's constructor acts only when the process's program (argv[1]
   of the Wine process) is inside the game's install directory. Wine names a program the way it was started: the game,
   which Steam starts by its Unix path, as a Unix path (compared with `STEAM_COMPAT_INSTALL_PATH`, case-sensitive, both
   resolved with `realpath` so a symlinked library matches), and a program found through Wine, such as a launcher's
   child or `explorer.exe`, as a Windows path (compared with `GLUON_GAME_DIRECTORY`, without case); both match whole
   path components. A launcher in the game's folder and the game it starts both qualify; every Wine program is outside
   the folder however it is started, and one `gluon: overlay: loader:` line says which program was skipped. In a
   qualifying process it `dlopen`s every library of `STEAM_DYLD_INSERT_LIBRARIES`, then `GLUON_OVERLAY_SHIM`, then calls
   `gluon_overlay_shim_install`. A failure is logged the same way and skipped; with neither directory set nothing loads
   and one `no game directory` line says so.
4. `lsteamclient` loads nothing. When the game uses Steamworks it looks `gluon_overlay_shim_set_active` up in the global
   namespace (the loader loaded the shim with `RTLD_GLOBAL`) and forwards `GameOverlayActivated_t` to it.

`smoke.sh` checks the chain with stand-ins for Valve's overlay and the shim, in a game with and without Steamworks: one
process, the game's, loads each library once, and `wineserver` and Wine's programs load none.

A game without Steamworks has no `GameOverlayActivated_t`, so nothing tells the shim the overlay opened and input is not
blocked while it is open (unvalidated; see STATUS.md).

## Overlay shim

The universal `libgluon_overlay_shim.dylib` exports `gluon_overlay_shim_install(void)` and
`gluon_overlay_shim_set_active(int)`; the launcher sets `GLUON_OVERLAY_SHIM` to it when Steam passes overlay libraries,
unless the user turned it off ([CONFIGURATION.md](CONFIGURATION.md)), and the loader installs it. It must:

1. **Bridge Metal 4 presents:** D3DMetal 4 presents with `MTL4CommandQueue signalDrawable:` and `[drawable present]`,
   while Valve's overlay hooks the Metal 3 `presentDrawable:`; the shim presents the drawable through Metal 3 so the
   overlay draws on D3DMetal 4 frames.
2. **Support HDR and other drawable formats:** create matching variants of the overlay pipelines for `RGBA8Unorm`,
   `BGRA8Unorm`, `BGRA8Unorm_sRGB`, `RGB10A2Unorm`, `BGR10A2Unorm` and `RGBA16Float` drawables.
3. **Work when the overlay library loads late:** apply its `__interpose` entries after a `dlopen`, and route OpenGL
   presents (`-[NSOpenGLContext flushBuffer]`) to it.
4. **Block game input while the overlay is open**, letting key-up and button-up events through so nothing stays pressed.
5. **Degrade without crashing** when a class, symbol or format is missing.

The OpenGL fix (`libgluon_overlay_glfix.dylib`) stays a separate library so it can be turned off on its own.

### Facts about Valve's overlay

Measured on `gameoverlayrenderer.dylib` of build 1794536281 with `dyld_info -fixups`, `otool -ov`, `strings`,
disassembly and `dlopen` probes:

- Its `__DATA,__interpose` section has 15 entries: CGL/OpenGL present (`CGLFlushDrawable`, `glSwapAPPLE`,
  `CGLChoosePixelFormat`), cursor functions and `CFRunLoopRun`/`CFRunLoopRunInMode`.
- It installs its Metal hooks from a swizzled `-[NSApplication init]` (`steammetalhook_init`). When the library is
  loaded after the application already exists, those hooks are missing until something triggers that code.
- Its shaders are `steamoverlay_vs`, `steamoverlay_update_ps`, `steamoverlay_update_ps_hdr10`,
  `steamoverlay_update_ps_hdr10_pq` and `steamoverlay_nocolor_ps`, with cached pipelines for RGBA8, BGRA8, BGR10A2 and
  RGBA16Float.
- On a present it creates all its pipelines before opening any render encoder, so no overlay encoder exists before the
  first overlay pipeline.
- On Apple Silicon the concrete `MTL4CommandQueue` class implements `signalDrawable:` and `signalEvent:value:`.
- Wine (`winemac.drv`) reads events with `[NSApp nextEventMatchingMask:...]`, where the overlay reads its input, and
  dispatches them through `-[WineApplication sendEvent:]`; it presents OpenGL with `-[NSOpenGLContext flushBuffer]`.

## Ablation runs

Each candidate hook of the earlier enabler was disabled in turn on build 1794536281 and the result observed in Steam's
UI (Settings and Properties compatibility pages, the Install button of a Windows-only game, Shift+Tab, Stop) and in
`compat_log.txt` and `ps` output:

| Hook disabled | Result | Verdict |
|---|---|---|
| Compatibility manager init, tool lookup, Windows-only lookup, local redirect | Everything worked | Excluded |
| CEG DRM interception, desktop shortcut and icon hooks, focus workaround | Everything worked on the ablation games, none of which uses CEG | Excluded (CEG later added as `ceg_extract` and `ceg_servicecall`, see [CEG](#ceg-custom-executable-generation)) |
| `BIsCompatibilityToolEnabled` | The compatibility flag stayed 0 | Required (`compat_enable`) |
| `GetOSListOverrideForApp` | Uninstalled Windows-only games showed "Available for Windows" | Required (`oslist_override`) |
| WebUI route lookup | The compatibility picker stayed empty | Required (`compat_webui`) |
| `InternalSpecifyCompatTool` | No `NotifyStateChanged` after a change | Required (`compat_webui`) |
| `TerminateProcessByPid` | Stop did not end Wine and launcher processes | Required (`terminate_fallback`) |
| Launch wrapping | `/usr/bin/env` launch options work without it | Excluded |
| Spawn filter | The enabler leaked into `gluon waitforexitandrun` (`ps eww`) | Required (`spawn_filter`) |
| `steamui` patching | The Steam Play pages stayed hidden | Required (`webpatch`) |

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
