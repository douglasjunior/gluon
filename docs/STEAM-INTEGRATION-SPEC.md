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

## Environment Steam passes to `gluon`

Captured from the `gluon waitforexitandrun` process Steam started for 275390. The launcher's use of each variable is
described in [CONFIGURATION.md](CONFIGURATION.md) and [ARCHITECTURE.md](ARCHITECTURE.md).

| Variable | Value | Used for |
|---|---|---|
| `STEAM_COMPAT_CLIENT_INSTALL_PATH` | `.../Steam.AppBundle/Steam/Contents/MacOS` | Finding `steamclient.dylib` |
| `STEAM_DYLD_INSERT_LIBRARIES` | `steamloader.dylib` and `gameoverlayrenderer.dylib` | The overlay libraries the overlay loader loads into the game's process |
| `STEAM_COMPAT_DATA_PATH` | `.../steamapps/compatdata/<appid>` | The Wine prefix (`<path>/pfx`) |
| `STEAM_COMPAT_APP_ID`, `SteamAppId`, `SteamGameId` | `<appid>` | The game being launched |
| `STEAM_COMPAT_INSTALL_PATH` | `.../steamapps/common/<game>` | The game folder (D3D12 detection) |
| `STEAM_COMPAT_TOOL_PATHS`, `STEAM_EXTRA_COMPAT_TOOLS_PATHS` | `compatibilitytools.d` paths | Steam's compatibility-tool contract |
| `Steam3Master`, `SteamUser`, `SteamClientLaunch`, `SteamEnv` | Client connection data | Steamworks inside the game |
| `DYLD_FALLBACK_LIBRARY_PATH` | Game, Steam client and system folders | The launcher prepends Gluon's own libraries |
| `DYLD_INSERT_LIBRARIES` | Absent | Must never reach `gluon` or Wine |

Launch options: Steam on macOS does not run `VAR=value %command%` through a shell; it tries to execute `VAR=value` and
fails with `AppError_46` / OS Error 260 ("Failed to spawn process" in `console_log.txt`). `/usr/bin/env VAR=value
%command%` works, so the enabler does not wrap launches.

## Enabler

### What the Steam UI needs

The compatibility UI in `steamui/sp.js` uses the `CompatManager` WebUI service, not the older
`SteamClient.Apps.SpecifyCompatTool` (measured by searching all 271 JS files of build 1794536281). It calls:

- `CompatManager.GetCompatTools#1`: request `{1: appid}`; response `{1: tools[], 2: aliases[], 3:
  selected_tool_identifier, 4: default_tool_identifier}`; a tool is `{1: name, 2: display_name, 3: is_default, 4:
  is_active, 5: is_legacy, 6: is_incompatible}`, an alias `{1: alias, 2: display_name, 3: current_tool_name}`.
- `CompatManager.SpecifyCompatTool#1`: request `{1: appid, 2: tool_name}`; empty response.
- `CompatManager.NotifyStateChanged#1`: an empty notification the UI expects after a mapping changes.

The four UI gates (two `#AppProperties_CompatibilityPage` sites, `#Settings_Page_Compatibility` and
`#Settings_SteamPlay_SteamPlay`) call a function that returns `PLATFORM == "linux"`, so on macOS they hide the Steam
Play UI unless the script is patched.

### Features

Each feature exists because disabling it in an ablation run broke something users need (see
[Ablation runs](#ablation-runs)):

1. **`compat_enable`**: keep Steam Play enabled. `steamclient.dylib` starts with its compatibility flag off on macOS and
   loads local compatibility tools only when the host is Linux.
2. **`oslist_override`**: let Windows-only games install and launch when mapped to a compatibility tool, instead of
   "Available for Windows". Requests for `macos` are answered as `windows` when Steam has no override of its own.
3. **`compat_webui`**: serve `GetCompatTools` and `SpecifyCompatTool` and emit `NotifyStateChanged` after a change.
   Tools are reported as neither legacy nor incompatible.
4. **`webpatch`**: in the main `Steam Helper`, serve an in-memory patched copy of the `steamui` scripts that hold the
   compatibility gates, never changing files on disk. The anchor file names those scripts, because Steam moves UI code
   between files across updates. The feature is `ok` once every gate is patched and `failed` once every named script was
   opened without that; it stays `pending` when Steam serves its UI from the cache and never opens them.
5. **`spawn_filter`**: remove the enabler from `DYLD_INSERT_LIBRARIES` and `STEAM_DYLD_INSERT_LIBRARIES` in every child
   process, keeping other libraries, so games and Wine never load it.
6. **`terminate_fallback`**: when Steam's Stop cannot end a game started through Gluon (it is not an app bundle), send
   `SIGTERM` to it, and only to processes under the Gluon runtime or the game's install folder.

Out of scope, measured as unnecessary: desktop shortcut and icon hooks, default-tool fallbacks and redirections,
non-Steam `.exe` shortcuts, the focus-stealing workaround, and extra WebUI routes. CEG is not supported yet; see
[CEG (Custom Executable Generation)](#ceg-custom-executable-generation).

### CEG (Custom Executable Generation)

A CEG game ships its executable with holes that Steam fills with a per-user binary at launch. Measured on build
1794536281 with Just Cause 2 (app 8190, whose depot manifest marks `JustCause2.exe` with file flag 128,
CustomExecutable):

- The launch enters the `UpdatingDRM` task, and `steamui` calls `IClientAppManager::RequestCustomBinaries`, which starts
  a `CClientDRMDownloadJob`. Nothing in that path checks the platform or the compatibility tool.
- The job first extracts three DRM GUIDs from the executable. In the macOS `steamclient.dylib` that step
  (`ExtractDRMGuids`) is a stub: it logs `RequestCustomBinary: "<path>" 8190 ExtractDRMGuids failed <errno>` and
  extracts nothing. With the GUIDs left zero, the job finishes as `OnDRMDownloadJobFinish: 8190 (OK)` without sending a
  request, so the executable keeps its holes (21 page-aligned zero runs in `.text`, up to the entry point) and the game
  crashes on its first instructions.
- The macOS client has no PE-parsing code at all. The Linux client has the same job code and PE parsing, so it is the
  reference for the extraction. Where its three GUIDs come from is not known yet.
- These log lines are not written to Steam's log files on macOS. They were captured with a measurement build of the
  enabler that hooks `CDRM::OnDRMDownloadJobFinish` and the log call (branch `probe/ceg-drm-result`).

Supporting CEG means an enabler feature that performs the extraction the macOS client lacks, once the extraction rules
are known. The earlier enabler's CEG hooks were excluded below because the ablation games had no CEG.

### Anchors

Everything that depends on the Steam build lives in `components/enabler/anchors/<build>.json`, never in C code: the
strings that locate functions, the expected instruction values the locators verify, structure offsets and strides,
message ids and sizes, and the `steamui` anchors with the scripts that contain them. The build number comes from
`Steam.AppBundle/Steam/Contents/MacOS/package/steam_client_osx.manifest`.

- A file is accepted only if every key is present and every value is in range; offsets and sizes that index a buffer are
  checked against that buffer when the file loads.
- Values the locators can confirm in the binary are confirmed at startup; a mismatch fails that feature.
- Values that cannot be confirmed from code (C++ layouts of Steam's types) are kept in a separate `unverified_layout`
  section so their status is visible.
- Without a valid file for the running build, every hook into `steamclient.dylib` and `webpatch` refuse to install and
  report `unvalidated steam build`; `spawn_filter` still runs.

Producing the file for a new Steam build: [ANCHOR-MAINTENANCE.md](ANCHOR-MAINTENANCE.md).

### Status file

The enabler and `lsteamclient` report to a JSON Lines file that `Gluon.app` reads to warn the user when a Steam update
breaks something. Path: `GLUON_STEAM_STATUS_FILE`, else `$GLUON_APP_SUPPORT/steam-status.jsonl`, else
`~/Library/Application Support/gluon/steam-status.jsonl`.

```json
{"source":"enabler","event":"start","process":"steam_osx","steam_build":"<id>","time":"<ISO-8601 UTC>"}
{"source":"enabler","event":"feature","feature":"<name>","state":"ok","steam_build":"<id>","detail":"<short>","time":"..."}
{"source":"lsteamclient","event":"missing_interface","interface":"<name>","appid":"<id>","time":"..."}
```

- `process` is `steam_osx` or `steam_helper`; `feature` is one of the six names above; `state` is `ok`, `pending`,
  `failed` or `skipped` (disabled with `GLUON_ENABLER_DISABLE`).
- `pending` means "not decided yet" and is never shown as a failure; `failed` is written only when the failure is
  established.
- Lines are appended; the file is truncated only when it grows past a size limit. A reader takes the state of each
  feature after the latest `steam_osx` start, so missing-interface lines from a game still running across a Steam
  restart are kept.
- `Gluon.app` shows a notice for `failed` features and missing interfaces, stating whether the Steam build is the one
  Gluon was validated on.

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
   use the bridge and get no overlay.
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
| CEG DRM interception, desktop shortcut and icon hooks, focus workaround | Everything worked on the ablation games, none of which uses CEG | Excluded (CEG: see [CEG](#ceg-custom-executable-generation)) |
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

- **No leftovers:** before a run, between games and after it, end every game and Wine process (`Z:\...\*.exe`, anything
  under `steamapps/common/`, `gluon`, `gluon_bridge.exe`, `wineserver`, `C:\windows\*`). Leftover instances of a game
  make the next run of it misbehave; an overlay that activates but draws nothing was traced to four leftover instances.
  This must print nothing:

  ```bash
  ps -axo pid,command | grep -Ei 'wineserver|C:\\windows|Z:\\|steamapps/common/|dist/gluon/(gluon|bin/wine)|gluon_bridge\.exe' | grep -v grep
  ```

- **The right window:** to send Shift+Tab, bring the process that owns the game window to the front (the Wine process
  `Z:\...\<game>.exe`), not the launcher-side process under `steamapps/common`.
- **Leave Steam as found:** snapshot `config.vdf` (its `CompatToolMapping`), `compatibilitytools.d/`,
  `Steam.app/Contents/Info.plist` and `~/Library/Application Support/gluon/` first, and restore them afterwards.
  `install-steam.sh --uninstall-enabler` also clears Gluon from `CompatToolMapping`, so restore it after an uninstall
  test.
