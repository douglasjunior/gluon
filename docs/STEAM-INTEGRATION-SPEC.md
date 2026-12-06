# Steam Integration Behavior Specification

Status: Phase 0 deliverable for [ADR 0025](adr/0025-own-steam-integration.md) and [STEAM-INTEGRATION-PLAN.md](STEAM-INTEGRATION-PLAN.md).

This document specifies the **minimum observable behavior and public interface contracts** required for Gluon's own Steam integration across three components:

1. **Enabler** (`components/enabler`, Phase 3)
2. **`lsteamclient` macOS patches** (`patches/lsteamclient/`, Phase 1)
3. **Overlay shim** (`components/overlay-shim`, Phase 2)

All requirements below are derived from empirical measurements on a real macOS Steam client and from public interfaces (Steam's on-disk files, environment variables, `steamui` JS bundles, Valve's Proton `lsteamclient` source, Steamworks SDK headers, and Apple's Metal / OpenGL / CoreGraphics / dyld APIs).

---

## 1. Measured Environment

- **Date:** 2026-12-06
- **Host:** Apple Silicon Mac (macOS)
- **Steam client:** Public stable (`steam_client_osx`), build **`1794536281`** (bootstrapper version `6.1`)
- **Compatibility tool registration:** `~/Library/Application Support/Steam/compatibilitytools.d/gluon_proton` -> `dist/gluon` (`compatibilitytool.vdf` + `toolmanifest.vdf`, [ADR 0013](adr/0013-internal-tool-id-gluon-proton.md))
- **Verified titles used in measurements:**
  - `275390` — Guacamelee! Super Turbo Championship Edition (D3D9 / OpenGL)
  - `424840` — Little Nightmares (D3D11 / DXMT)
  - `292030` — The Witcher 3: Wild Hunt — Remastered (D3D12 / D3DMetal)
  - `990080` — Hogwarts Legacy (D3D12 / D3DMetal / HDR)

---

## 2. Steam Process Model and Launch Environment

### 2.1 Steam Processes on macOS

Measured with `ps` and `lsof` while Steam build `1794536281` was running:

| Process | Binary | Enabler needed? | Role |
|---|---|---|---|
| `steam_osx` | `Steam.AppBundle/Steam/Contents/MacOS/steam_osx` | **Yes** | Main Steam client; loads `steamclient.dylib`, `steamui.dylib`, `steamservice.dylib`. |
| Main `Steam Helper` (no `--type=` argument) | `Steam Helper.app/Contents/MacOS/Steam Helper` | **Yes** | Main CEF process; opens `steamui/sp.js` and other UI chunks from disk. |
| Child `Steam Helper` (`--type=gpu-proc`, `--type=utility`, `--type=renderer`, `--monitor-self-...`) | `Steam Helper.app/Contents/MacOS/Steam Helper` | No (must be ignored if inherited) | Sandboxed/typed CEF subprocesses; enabler constructor must be a no-op when `--type=` is present. |
| `ipcserver` | `Steam.AppBundle/Steam/Contents/MacOS/ipcserver` | No | Standalone IPC helper; does not load the enabler. |
| Compatibility tool / game processes (`gluon`, `wine`, `game.exe`) | `compatibilitytools.d/gluon_proton/gluon` | **Must NOT inherit enabler** | `DYLD_INSERT_LIBRARIES` containing the enabler must be stripped before exec/spawn. |

### 2.2 Environment Passed by Steam to `gluon`

Captured directly from `gluon waitforexitandrun` (`pid 20601`) launched by Steam for AppID `275390`:

| Variable | Observed value / format | Consumer |
|---|---|---|
| `STEAM_COMPAT_CLIENT_INSTALL_PATH` | `.../Steam.AppBundle/Steam/Contents/MacOS` | `gluon` (`EnvBuilder`), `lsteamclient` (locates `steamclient.dylib`) |
| `STEAM_DYLD_INSERT_LIBRARIES` | `.../MacOS/steamloader.dylib:.../MacOS/gameoverlayrenderer.dylib` | `gluon` (appends `libgluon_overlay_glfix.dylib`), `lsteamclient` (dlopens overlay) |
| `STEAM_COMPAT_DATA_PATH` | `.../Steam/steamapps/compatdata/<appid>` | `gluon` (`WINEPREFIX = <path>/pfx`) |
| `STEAM_COMPAT_APP_ID` | `<appid>` | `gluon` |
| `STEAM_COMPAT_INSTALL_PATH` | `.../Steam/steamapps/common/<game>` | `gluon` (D3D12 scan root) |
| `STEAM_COMPAT_LIBRARY_PATHS` | `.../Steam/steamapps` | Steam / Proton contract |
| `STEAM_COMPAT_MOUNTS` | `.../Steam/steamapps/common/Steamworks Shared` | Steam / Proton contract |
| `STEAM_COMPAT_PROTON` | `1` | Steam / Proton contract |
| `STEAM_COMPAT_SHADER_PATH` | `.../Steam/steamapps/shadercache/<appid>` | Steam / Proton contract |
| `STEAM_COMPAT_TOOL_PATHS` | `.../Steam/compatibilitytools.d/gluon_proton/.` | Steam / Proton contract |
| `STEAM_EXTRA_COMPAT_TOOLS_PATHS` | `.../Steam/compatibilitytools.d` | Steam / Proton contract |
| `STEAM_APP_BUNDLE_PATH` | `/Applications/Steam.app` | Steam |
| `STEAM_CLIENT_CONFIG_FILE` | `.../Steam.AppBundle/Steam/Contents/MacOS/steam.cfg` | Steam |
| `SteamAppId`, `SteamGameId`, `SteamOverlayGameId` | `<appid>` | `gluon` (`Context.appId`), `lsteamclient`, overlay |
| `SteamClientLaunch`, `SteamEnv` | `1` | Steamworks |
| `Steam3Master` | `127.0.0.1:57343` | Steamworks |
| `SteamUser`, `SteamAppUser` | `<account>` | Steamworks |
| `SteamVirtualGamepadInfo_Proton` | `.../Steam/config/virtualgamepadinfo.txt` | Steam Input |
| `SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD` | `1` | SDL / Wine |
| `SDL_GAMECONTROLLER_IGNORE_DEVICES` | Comma-separated VID/PID list | SDL / Wine |
| `SDL_JOYSTICK_HIDAPI_STEAMXBOX` | `0` | SDL / Wine |
| `DYLD_FALLBACK_LIBRARY_PATH` | `<game>:<game>/bin:.../MacOS:/usr/local/lib:/lib:/usr/lib` | `gluon` prepends `ctx.lib` (and GPTK `external/` when present) |
| `DYLD_INSERT_LIBRARIES` | **Absent** (stripped by enabler's spawn filter) | Must never leak into `gluon` or Wine |

---

## 3. Enabler Specification (Phase 3 — `components/enabler`)

### 3.1 SteamUI Compatibility UI Finding

Inspection of `~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamui/sp.js` on build `1794536281` confirms:

- `sp.js` uses the **newer `CompatManager` WebUI service**, NOT `SteamClient.Apps.SpecifyCompatTool` (0 occurrences of `ForceCompatTool` or `BIsCompatibilityToolEnabled` in `steamui/*.js`; `CompatManager`, `GetCompatTools`, and `SpecifyCompatTool` appear in `sp.js`).
- The WebUI routes called by `sp.js` are:
  - `CompatManager.GetCompatTools#1` (`CCompatManager_GetCompatTools_Request` -> `CCompatManager_GetCompatTools_Response` containing `CMsgCompatManagerTool` and `CMsgCompatManagerAlias` entries)
  - `CompatManager.SpecifyCompatTool#1` (`CCompatManager_SpecifyCompatTool_Request` `{ appid, tool_name }` -> `CCompatManager_SpecifyCompatTool_Response`)
  - `CompatManager.NotifyStateChanged#1` (client-to-UI notification emitted when tool mappings change)
- **Consequence for Phase 3:** Gluon's enabler **must** register and serve `CompatManager.GetCompatTools#1`, `CompatManager.SpecifyCompatTool#1`, and emit `CompatManager.NotifyStateChanged#1`.

### 3.2 Hook Ablation Measurements

Every hook in the current enabler was tested by disabling it via `NOTPROTON_DISABLE` and observing `notproton.log`, `logs/compat_log.txt`, process environments, and interactive Steam flows:

| Hook / Group | Run | Observed behavior when disabled | Verdict |
|---|---|---|---|
| `CCompatManager::Init` | Run A | All 4 user flows (Settings → Compatibility, Properties → Compatibility + Gluon, Windows-only Install, Launch + Overlay + Stop) passed. | **Excluded** |
| `CCompatManager::FindToolForTargetApp` | Run A | Passed; Gluon uses explicit `config.vdf` mappings (`gluon_proton`), not implicit CrossOver fallback. | **Excluded** |
| `CCompatManager::WindowsOnlyLookup` | Run A | Passed; Gluon does not map non-Steam `.exe` shortcuts to CrossOver. | **Excluded** |
| `CCompatManager::ResolveCompatToolForApp.local_redirect` | Run A | Passed; Gluon registers `gluon_proton` locally via `compatibilitytools.d`, never redirecting a Depot AppID tool. | **Excluded** |
| `CDRM::RequestCustomBinary`, `CClientDRMDownloadJob::ExtractGUIDsFromFile`, `CDRM::OnDRMDownloadJobFinish`, `CWorkItemFunctionCall::ThreadProcess` | Run A | Passed; CEG DRM interception is outside Gluon's single-player scope. | **Excluded** |
| `shortcut-exe`, `shortcut-icon`, `shortcut-bundle-icon` (`steamui.dylib`) | Run A | Passed; Gluon does not create macOS `.app` desktop shortcuts for Steam games. | **Excluded** |
| `activate` (`VGUIApplicationDelegate`) | Run A | Passed; focus-stealing workaround is not required for Gluon flows. | **Excluded** |
| `CCompatManager::BIsCompatibilityToolEnabled` | Run B | `steamclient.dylib`'s internal enabled flag starts at `0` on macOS (`first enabled query, the flag was 0`). Without forcing it to `1`, Steam disables Steam Play (`CCacheOffSteamPlayStateJob` / compat queries return disabled). | **Required** |
| `CCompatManager::GetOSListOverrideForApp.oslist_gate` | Run C | Installed games with an existing mapping still launch, but uninstalled Windows-only games fail the OS-list platform gate and show "Available for Windows" instead of an enabled **Install** button. | **Required** |
| `CWebUITransport::RouteLookup` | Run D | `CompatManager.GetCompatTools#1` and `CompatManager.SpecifyCompatTool#1` are never registered/served; `sp.js` receives no tools and the compatibility picker is empty. | **Required** |
| `CCompatManager::InternalSpecifyCompatTool` | Run E | Tool selection still writes mappings, but `CompatManager.NotifyStateChanged#1` is not emitted when global/per-app mappings change, leaving `sp.js` UI state stale. | **Required** |
| `CAppManager::TerminateProcessByPid` | Run F | Stopping a running Wine/launcher process from Steam fails when macOS `NSRunningApplication` lookup returns 0 for non-bundled processes; `SIGTERM` fallback is needed for Steam's **Stop** button. | **Required** |
| `launch` (`V_ParseShellCommandLinePOSIX` + `SteamVRSupportCheck`) | Run G | Steam spawns `gluon` directly without `/bin/sh -c`, so Steam Launch Options such as `GLUON_LOG=1 %command%` are not interpreted by a shell and unquoted backslashes in arguments are lost. | **Required** |
| `spawn` (`execve`, `posix_spawn`, `posix_spawnp`) | Run H | Verified via `ps eww` on `gluon waitforexitandrun`: `DYLD_INSERT_LIBRARIES=.../libgluon_enabler.dylib` leaks directly into `gluon` and all child processes. | **Required** |
| `webpatch` (`open`/`openat`/`fopen` interpose in `Steam Helper`) | Run A–H | Required so `steamui/sp.js` exposes the Steam Play settings section and per-game Compatibility tab on macOS. | **Required** |

### 3.3 Minimum Required Feature Set (`components/enabler`)

Gluon's enabler (arm64, C with Dobby from `third_party/dobby`) shall implement **only** these 7 behaviors:

1. **Global compatibility enablement:** Force `CCompatManager`'s internal enabled flag to `1` and answer `BIsCompatibilityToolEnabled` as enabled on macOS.
2. **Windows-only platform eligibility:** Force the OS-list override gate in `CCompatManager::GetOSListOverrideForApp` so Windows-only titles are installable and runnable when a compatibility tool is selected.
3. **`CompatManager` WebUI service:** Register handlers on `CWebUITransport` for `CompatManager.GetCompatTools#1` and `CompatManager.SpecifyCompatTool#1`, and emit `CompatManager.NotifyStateChanged#1` when `CCompatManager::InternalSpecifyCompatTool` runs.
4. **In-memory SteamUI `sp.js` patching:** In the main `Steam Helper` process (no `--type=`), interpose `open`, `openat`, and `fopen` (via `__DATA,__interpose`) for `steamui/sp.js` to patch only the macOS compatibility UI gates in memory via an anonymous temp fd (never modifying `sp.js` on disk).
5. **Shell launch option wrapping:** Rebind `V_ParseShellCommandLinePOSIX` in `steamclient.dylib` so compatibility-tool command lines run via `/bin/sh -c`, and preserve backslashes in game arguments.
6. **Child process `DYLD_INSERT_LIBRARIES` filtering:** Hook `execve`, `posix_spawn`, and `posix_spawnp` in `steam_osx` and main `Steam Helper` so:
   - `steam_osx` and `Steam Helper` keep `DYLD_INSERT_LIBRARIES` (surviving Steam's self-relaunch/helper spawns);
   - compatibility tool launches (`STEAM_COMPAT_DATA_PATH` present) have `DYLD_INSERT_LIBRARIES` stripped (overlay libraries arrive via `STEAM_DYLD_INSERT_LIBRARIES`);
   - all other child processes have the enabler path removed from `DYLD_INSERT_LIBRARIES`.
7. **Stop-button process termination fallback:** Hook `CAppManager::TerminateProcessByPid`; when the original returns `0` for a positive PID, send `SIGTERM` so Steam's **Stop** button terminates `gluon` / Wine cleanly.

### 3.4 Explicitly Excluded Features

Gluon's enabler shall **not** implement:
- CEG DRM hooks (`CDRM::*`, `CClientDRMDownloadJob::*`, `steamservice.dylib` hooks)
- Desktop `.app` shortcut creation or icon hooks (`steamui.dylib` hooks, `CUserShortcuts::*`)
- CrossOver default tool fallback or Depot AppID redirect (`FindToolForTargetApp`, `ResolveCompatToolForApp.local_redirect`)
- Non-Steam `.exe` shortcut lookup (`WindowsOnlyLookup`)
- `VGUIApplicationDelegate` focus-stealing hook (`activate`)
- `NotProton.*` WebUI routes, `nativeplatform`/`appinfo` reader, or custom runner/build/plugin management

### 3.5 Steam-Update Resilience and Observability Contract

- **Per-feature degradation:** Each of the 7 features initializes and degrades independently. A signature miss or hook failure in one feature logs an error and disables only that feature without disabling the others or crashing Steam.
- **Visible failure reporting:** The enabler writes a structured status file under `~/Library/Application Support/gluon/` (per-feature status + Steam build id). `Gluon.app` reads this file so the UI can warn the user when a Steam update breaks a feature, instead of silently disappearing from the picker.
- **Anchor database and fixtures:** Code locations are resolved from structural anchors (strings, RTTI names, call relations) stored in Gluon's own database under `~/Library/Application Support/gluon/` (migrating cleanly from `~/Library/Application Support/notproton/` on upgrade per [STEAM-INTEGRATION-PLAN.md](STEAM-INTEGRATION-PLAN.md)), with fixture tests for both anchor resolution and `sp.js` transforms.

---

## 4. `lsteamclient` macOS Specification (Phase 1 — `patches/lsteamclient/`)

### 4.1 Upstream Proton Check (`ISteamNetworkingSocketsSerialized005`)

- Verified on `ValveSoftware/Proton` GitHub branches `experimental_10.0`, `experimental_11.0` (HEAD `9b2d233cff80`, 2026-12-03), and `bleeding-edge` (HEAD `170de4f3b51d`, 2026-12-06):
  - `lsteamclient/Makefile.in` wraps only `SteamNetworkingSocketsSerialized002` and `003`.
  - `lsteamclient/steamworks_sdk_165/` does not include `isteamnetworkingsocketsserialized.h`.
- Verified on macOS `steamclient.dylib` (build `1794536281`): exports `SteamNetworkingSocketsSerialized001` through `SteamNetworkingSocketsSerialized005`.
- **Conclusion:** Phase 1 **still requires** the `ISteamNetworkingSocketsSerialized005` binding patch.

### 4.2 Pinning and Required Behavioral Patches

- **Pinning:** Proton's `lsteamclient` source tree (currently commit `164e0ccd2ea2b1ec2e5d08dc97f65b184c2539ca`) is pinned as an archive component in `sbom.cdx.json` and fetched/verified through `scripts/deps.sh` (replacing `third_party/NotProton/lsteamclient/fetch.sh` parsing).
- **Patches under `patches/lsteamclient/`** (one patch per behavior, each with a header explaining what and why):
  1. **64-bit `steamclient64.dll` lookup & vtable passthrough (`steamclient_main.c`):** Check `GetModuleHandleW(L"steamclient64.dll")` before `steamclient.dll`, and return `vtable` directly in `alloc_vtable` on `x86_64`/`aarch64`.
  2. **macOS `steamclient.dylib` loading & optional interface checks (`unixlib.cpp`):** On `__APPLE__`, load `$STEAM_COMPAT_CLIENT_INSTALL_PATH/steamclient.dylib` (fallback to default macOS Steam path), and treat `Steam_IsKnownInterface` (default `true`) and `Steam_NotifyMissingInterface` (no-op) as optional `dlsym` lookups because macOS `steamclient.dylib` does not export them.
  3. **macOS Steam Input keycode stub (`unix_steam_input_manual.cpp`):** On `__APPLE__`, `manual_convert_nNativeKeyCode` returns `0` (no X11 keysym table on macOS).
  4. **Overlay loading & activation callback (`unixlib.cpp`):** On `__APPLE__` during `steamclient_init`, `dlopen` `GLUON_OVERLAY_SHIM` and each colon-separated entry in `STEAM_DYLD_INSERT_LIBRARIES`, then call `gluon_overlay_shim_install()`. Forward `GameOverlayActivated_t` (`m_iCallback == 0x14b`) state byte to `gluon_overlay_shim_set_active(int)` via `dlsym(RTLD_DEFAULT, ...)`.
  5. **Build & path/array safety fixes (`unixlib.cpp`):** Define `NOMINMAX` before Wine headers (for `std::max` in `collapse_path`), initialize `buffer = NULL` in `get_unix_file_name`, guard bounds/nulls in URL/path helpers and `steamclient_dos_to_unix_path_array` (`delete[] array`).
  6. **`ISteamNetworkingSocketsSerialized005` binding:** Add SDK header and generated/manual wrapper for `SteamNetworkingSocketsSerialized005`.

---

## 5. Overlay Shim Specification (Phase 2 — `components/overlay-shim`)

### 5.1 Public Contract with `lsteamclient` and Launcher

- Built as a universal (`arm64` + `x86_64`) dylib: `dist/gluon/lib/libgluon_overlay_shim.dylib`.
- Launcher (`EnvBuilder`) sets `GLUON_OVERLAY_SHIM=<lib>/libgluon_overlay_shim.dylib` when `STEAM_DYLD_INSERT_LIBRARIES` is non-empty and `GLUON_NO_OVERLAY_SHIM` is unset/empty (honoring `settings.json`'s `overlayShim` toggle).
- Exported C symbols called by `lsteamclient`:
  - `void gluon_overlay_shim_install(void)` — called after `STEAM_DYLD_INSERT_LIBRARIES` is `dlopen`ed.
  - `void gluon_overlay_shim_set_active(int active)` — called on `GameOverlayActivated_t` (`0x14b`).

### 5.2 Required Observable Behaviors

1. **Metal 4 to Metal 3 present bridging:** D3DMetal 4 commits frames via `MTL4CommandQueue signalDrawable:` / `[drawable present]`, whereas Valve's `gameoverlayrenderer.dylib` swizzles Metal 3 `presentDrawable:`. The shim must bridge `signalDrawable:` to a Metal 3 `presentDrawable:` (synchronized with a shared event) so the overlay sees and composites onto D3DMetal 4 frames.
2. **HDR and pixel-format pipeline variants:** Support `BGRA8Unorm` (70/80), `BGRA8Unorm_sRGB` (81), `RGB10A2Unorm` (90), `BGR10A2Unorm` (94), and `RGBA16Float` (115) drawables by creating/caching matching overlay render pipeline state variants.
3. **Late-loaded overlay interpose & OpenGL present routing:** Because `lsteamclient` loads `gameoverlayrenderer.dylib` via `dlopen` after process startup, apply its `__DATA,__interpose` hooks at runtime and hook `NSOpenGLContext flushBuffer` so OpenGL (`wined3d`) presents reach the overlay.
4. **Input blocking while overlay is open:** When `gluon_overlay_shim_set_active(1)` is active, block game mouse/keyboard input from reaching the Wine window until `gluon_overlay_shim_set_active(0)` restores it.
5. **Graceful degradation:** Missing Metal 4 classes, missing overlay symbols, or unsupported formats must log and degrade cleanly without crashing the game.
6. **Open Phase 2 ADR decision:** Decide whether `components/overlay-glfix` (`libgluon_overlay_glfix.dylib`) merges into `components/overlay-shim` or remains a separate library.
