# Steam integration behavior specification

Status: Phase 0 deliverable for [ADR 0025](adr/0025-own-steam-integration.md) and
[STEAM-INTEGRATION-PLAN.md](STEAM-INTEGRATION-PLAN.md).

This document specifies the minimum observable behavior and public interface contracts required for Gluon's own
Steam integration across three components:

1. Enabler (`components/enabler`, phase 3)
2. `lsteamclient` macOS patches (`patches/lsteamclient/`, phase 1)
3. Overlay shim (`components/overlay-shim`, phase 2)

Requirements are derived from empirical measurements on a real macOS Steam client and from public interfaces
(Steam's on-disk files, environment variables, `steamui` JS bundles, Valve's Proton `lsteamclient` source,
Steamworks SDK headers, and Apple's Metal, OpenGL, CoreGraphics, and dyld APIs). Implementation details of
other projects are omitted from the requirements; the ablation measurements using the current enabler are
recorded separately in the final section.

## Measured environment

- Date: 2026-12-06
- Host: Apple Silicon Mac (macOS)
- Steam client: public stable (`steam_client_osx`), build `1794536281` (bootstrapper version `6.1`)
- Current enabler signature database loaded during measurements: `1790904859.json` running against Steam
  build `1794536281`
- Compatibility tool registration: `~/Library/Application Support/Steam/compatibilitytools.d/gluon_proton` ->
  `dist/gluon` (`compatibilitytool.vdf` + `toolmanifest.vdf`, [ADR 0013](adr/0013-internal-tool-id-gluon-proton.md))
- Installed titles used in checks: `275390` (Guacamelee! Super Turbo Championship Edition, D3D9/OpenGL),
  `424840` (Little Nightmares, D3D11/DXMT), `292030` (The Witcher 3: Wild Hunt — Remastered, D3D12/D3DMetal),
  `990080` (Hogwarts Legacy, D3D12/D3DMetal/HDR)

## Steam process model and launch environment

### Steam processes on macOS

Measured with `ps` and `lsof` while Steam build `1794536281` was running:

| Process | Binary | Enabler needed? | Role |
|---|---|---|---|
| `steam_osx` | `Steam.AppBundle/Steam/Contents/MacOS/steam_osx` | Yes | Main Steam client; loads `steamclient.dylib`, `steamui.dylib`, `steamservice.dylib`. |
| Main `Steam Helper` (no `--type=` argument) | `Steam Helper.app/Contents/MacOS/Steam Helper` | Yes | Main CEF process; opens `steamui/*.js` chunks from disk. |
| Child `Steam Helper` (`--type=gpu-proc`, `--type=utility`, `--type=renderer`, `--monitor-self-...`) | `Steam Helper.app/Contents/MacOS/Steam Helper` | No (must be ignored if inherited) | Typed CEF subprocesses; enabler constructor must be a no-op when `--type=` is present. |
| `ipcserver` | `Steam.AppBundle/Steam/Contents/MacOS/ipcserver` | No | Standalone IPC helper; does not load the enabler. |
| Compatibility tool / game processes (`gluon`, `wine`, `game.exe`) | `compatibilitytools.d/gluon_proton/gluon` | Must not inherit enabler | `DYLD_INSERT_LIBRARIES` containing the enabler must be stripped before exec/spawn. |

### Environment passed to `gluon`

Captured from `gluon waitforexitandrun` (`pid 20601`) launched by Steam for AppID `275390`, alongside the
paths added by the launcher (`EnvBuilder`) before starting Wine:

| Variable | Observed value / format | Consumer / launcher behavior |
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
| `DYLD_FALLBACK_LIBRARY_PATH` | `<game>:<game>/bin:.../MacOS:/usr/local/lib:/lib:/usr/lib` | `gluon` prepends `ctx.lib`, GPTK `external/` (when present), and the Steam client directory |
| `DYLD_FALLBACK_FRAMEWORK_PATH` | (set by launcher when GPTK is present) | `gluon` prepends GPTK `external/` when present |
| `DYLD_INSERT_LIBRARIES` | Absent (stripped by enabler's spawn filter) | Must never leak into `gluon` or Wine |

## Enabler requirements (phase 3)

### Compatibility UI finding

Inspection of `~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamui/*.js` on
build `1794536281` confirms:

- The UI uses the newer `CompatManager` WebUI service, not `SteamClient.Apps.SpecifyCompatTool` (zero matches
  for `ForceCompatTool` or `BIsCompatibilityToolEnabled` across all 271 JS files; `CompatManager`,
  `GetCompatTools`, and `SpecifyCompatTool` appear in `sp.js`).
- The WebUI routes called by the UI are `CompatManager.GetCompatTools#1`
  (`CCompatManager_GetCompatTools_Request` -> `CCompatManager_GetCompatTools_Response` with
  `CMsgCompatManagerTool` and `CMsgCompatManagerAlias` entries), `CompatManager.SpecifyCompatTool#1`
  (`CCompatManager_SpecifyCompatTool_Request` `{ appid, tool_name }` ->
  `CCompatManager_SpecifyCompatTool_Response`), and `CompatManager.NotifyStateChanged#1` (notification
  emitted when tool mappings change).
- Consequently, phase 3 must serve the `CompatManager` WebUI routes.

### Minimum required feature set

Gluon's enabler (`components/enabler`, arm64, C with Dobby from `third_party/dobby`) shall implement these
six behaviors:

1. Global compatibility enablement: keep Steam Play enabled on macOS (measured internal state in
   `steamclient.dylib` starts disabled on macOS).
2. Windows-only platform eligibility: allow Windows-only titles to be installed and launched when mapped to
   a compatibility tool, instead of showing "Available for Windows".
3. `CompatManager` WebUI service: serve `CompatManager.GetCompatTools#1` and
   `CompatManager.SpecifyCompatTool#1`, and emit `CompatManager.NotifyStateChanged#1` whenever global or
   per-app compatibility tool mappings change.
4. In-memory SteamUI patching: in the main `Steam Helper` process (no `--type=`), intercept read-only opens
   of any `steamui/**/*.js` file and return an in-memory transformed copy (never modifying files on disk) only
   when the compatibility UI anchors match. On build `1794536281` only `sp.js` matches, but the matcher must
   evaluate any `steamui/**/*.js` chunk because Steam moves UI code between chunks across updates.
5. Child process `DYLD_INSERT_LIBRARIES` filtering: intercept `execve`, `posix_spawn`, and `posix_spawnp` in
   `steam_osx` and main `Steam Helper` so `steam_osx` and `Steam Helper` keep `DYLD_INSERT_LIBRARIES`,
   compatibility tool launches (`STEAM_COMPAT_DATA_PATH` present) have `DYLD_INSERT_LIBRARIES` stripped, and
   all other child processes have the enabler path removed from `DYLD_INSERT_LIBRARIES`.
6. Stop-button process termination fallback: when Steam's Stop action fails to terminate a non-bundled Wine
   or launcher process via macOS application lookup, fall back to sending `SIGTERM` to its PID.

Note on Steam Launch Options (`VAR=val %command%`): measured on Steam build `1794536281` with `gluon_proton`, macOS
Steam does not parse `VAR=val %command%` through a shell; it tries to exec `VAR=val` directly and fails with
`AppError_46` / OS Error 260 (`"Failed to spawn process"` in `console_log.txt`). Using
`/usr/bin/env VAR=val %command%` works without an enabler shell-wrapping hook, so a seventh enabler feature is not
needed (documented in [CONFIGURATION.md](CONFIGURATION.md)).

### Explicitly excluded features

Gluon's enabler shall not implement CEG DRM interception (`steamservice.dylib` or `CDRM::*`), desktop
`.app` shortcut creation or icon hooks (`steamui.dylib`), CrossOver default tool fallback or Depot AppID
redirection, non-Steam `.exe` shortcut lookup, the `VGUIApplicationDelegate` focus-stealing workaround,
`NotProton.*` WebUI routes, or `nativeplatform` / `appinfo` helpers.

### Steam-update resilience and observability contract

- Per-feature degradation: each of the six features initializes and degrades independently. A signature miss
  or hook failure disables only that feature and logs the reason without disabling the others or crashing
  Steam.
- Visible failure reporting: the enabler writes a structured status file under
  `~/Library/Application Support/gluon/` (per-feature state and Steam build id) that `Gluon.app` reads, so
  the UI can warn the user when a Steam update breaks a feature.
- Status file JSONL contract (`GLUON_STEAM_STATUS_FILE`, defaulting to `$GLUON_APP_SUPPORT/steam-status.jsonl`
  or `~/Library/Application Support/gluon/steam-status.jsonl`):
  - Process start record:
    `{"source":"enabler","event":"start","process":"steam_osx|steam_helper","steam_build":"<id>","time":"<ISO-8601 UTC>"}`
  - Per-feature record (one line per feature per Steam start):
    `{"source":"enabler","event":"feature","feature":"<name>","state":"ok|pending|failed|skipped","steam_build":"<id>","detail":"<short>","time":"<ISO-8601 UTC>"}`
  - Canonical feature names: `compat_enable`, `oslist_override`, `compat_webui`, `webpatch`, `spawn_filter`,
    `terminate_fallback`.
  - `webpatch` status semantics: at main `Steam Helper` init, if disabled via `GLUON_ENABLER_DISABLE`, `webpatch`
    writes `"skipped"`; if `<build>.json` is missing or unvalidated, `webpatch` refuses to install hooks and writes
    `"failed"` (`"unvalidated steam build"`); if `open`/`openat`/`fopen` symbol resolution or hook installation
    fails, it writes `"failed"`; otherwise it writes `"pending"` (`"detail": "awaiting steamui JS"`), never a
    provisional `"failed"`. Inside `open`/`openat`/`fopen`, `webpatch` inspects only the single
    `steamui/**/*.js` file being opened (no directory scans or sibling reads) and tracks which required anchors from
    `webpatch.anchors` (`WEBPATCH_ANCHOR_MAX = 8`, enforced at anchor DB load) have been patched in memory across
    opened files, using `webpatch.gate_scan_back` and `webpatch.replacement` from the validated anchor file (zero
    UI anchors, scan distances, or replacements are embedded in C code). A transient I/O error (such as
    `create_mem_fd_with_contents` failing) is logged and leaves the file unmodified without marking `webpatch`
    `"failed"`. It transitions `pending -> ok` (`"all steamui anchors patched"`) only once **all** required anchors have
    `steamui/**/*.js` open that does not immediately satisfy all required anchors, `webpatch` spawns at most one
    detached background verifier thread per `Steam Helper` process (off the `open()` path) that waits a
    `WEBPATCH_VERIFY_DELAY_SEC = 5` second grace period (exiting immediately with zero disk reads if `"ok"` is reached
    during normal startup) and otherwise walks `steamui/` using the unhooked `open` while following symlinks with
    cycle detection, bounded by `WEBPATCH_VERIFY_MAX_DEPTH = 8`, `WEBPATCH_VERIFY_MAX_FILES = 1024`,
    `WEBPATCH_MAX_JS_BYTES = 32 MiB` per file, and `WEBPATCH_VERIFY_MAX_TOTAL_BYTES = 128 MiB` total. Only if that
    scan completes (`scan_complete == true`) with at least one required anchor unpatchable across `steamui/` does
    `webpatch` transition `pending -> failed`; an incomplete or bounded scan leaves `webpatch` `"pending"`. When
    Steam serves `steamui` from CEF cache without opening any JS file (or after a bounded scan), `webpatch` stays
    `"pending"` for the whole helper session. `Gluon.app` (`SteamCompatibilityNotice.make`) shows the "Steam
    compatibility" notice only for `"failed"` features (or `missing_interface`), and shows no notice for `"ok"`,
    `"pending"`, or `"skipped"`. Per Steam start (`steam_osx` `start`), `GluonCore`'s status reader resets all
    features; per `Steam Helper` restart (`steam_helper` `start` + `webpatch: pending`), `webpatch` resets to
    `"pending"`.
- Anchor database and fixtures: `components/enabler/anchors/<build>.json` (schema v2, installed to
  `~/Library/Application Support/gluon/anchors/<build>.json`) is the **authoritative source of truth** for all
  per-build Steam offsets, strides, message IDs, scan windows, instruction immediates, and timeouts (cleaning up
  Gluon-copied legacy signature files on upgrade per [STEAM-INTEGRATION-PLAN.md](STEAM-INTEGRATION-PLAN.md)).
  Within `anchors.compat_webui`, dynamically verified anchors/offsets (`tools_vec_offset`, `mappings_map_offset`,
  `msg_body_vec_offset`, `reply_msg_type`, `reply_alloc_size`, etc.) are separated from build-pinned C++ layout
  constants in `unverified_layout` that cannot be instruction-verified at load time. Every key in the schema is
  required and validated by name (including `arch == "arm64"` and `webpatch.replacement`); when `<build>.json` is
  missing or fails validation, all `steamclient.dylib` binary hooks and `webpatch` are refused (`"failed"` /
  `"unvalidated steam build"`), while `spawn_filter` still runs. Procedure for new Steam builds:
  [ANCHOR-MAINTENANCE.md](ANCHOR-MAINTENANCE.md).
- Policy choices: `oslist_override` maps `"macos"` requests to `"windows"` when Steam has no native override;
  `compat_webui` reports `is_legacy=false` and `is_incompatible=false` for listed compatibility tools.

### Measured enabler interfaces (build `1794536281`, historical phase-0 baseline)

Historical empirical measurements recorded in phase 0 on Steam client build `1794536281` (`steamclient.dylib` arm64
slice via `strings`, `otool`, and `lldb --batch` offline disassembly; `steamui/sp.js` and `steamui/library.js` via text
inspection). **Runtime code does not embed these values; `components/enabler/anchors/<build>.json` is the sole
authoritative source of truth.**

- Steam build ID source: `~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/package/`
  `steam_client_osx.manifest` (`"version" "1794536281"`).
- `steamclient.dylib` (arm64) structural anchors:
  - `CCompatManager::BIsCompatibilityToolEnabled`: string `"CCompatManager::BIsCompatibilityToolEnabled"`,
    enabled flag offset (`0x810`) decoded from the `ldrb w?, [x19, #imm]` instruction following the VProf
    enter-scope call; `CCompatManager::CCompatManager()` initializes `+0x810` via `cset w8, eq` (`0x6bab8c`)
    after comparing host OS to `"linux"`, so patching that `cset` to `mov w8, #1` ensures local
    `compatibilitytools.d/` manifests load at startup.
  - `CCompatManager::GetOSListOverrideForApp`: string `"pTool != nullptr"` cross-checked with the `bl` call
    from `BIsCompatibilityToolEnabled`. Checks `V_stristr(target_oslist, pTool->to_oslist)` (`+0x80`) and
    returns `pTool->from_oslist` (`+0x78`).
  - `CCompatManager::InternalSpecifyCompatTool`: string `"CCompatManager::InternalSpecifyCompatTool"`,
    signature `(void *this, uint32_t appid, const char *tool_name, const char *config, int priority)`.
  - `CCompatManager` fields: `m_vecCompatTools` (`+0x320`, `CompatTool_t` stride `0x138`: `name` `+0x40`,
    `display_name` `+0x50`, `from_oslist` `+0x78`, `to_oslist` `+0x80`) and `m_mapAppMappings` (`+0x3f8`,
    `CUtlHashMap<uint32_t, AppMapping_t*>` nodes at `+0x30`, count at `+0x48`, stride `0x18`, `key` at
    `+0x08`, `val` at `+0x10`, `AppMapping_t::name` at `+0x00`), decoded from `CCompatManager::Validate`
    string xrefs (`"m_vecCompatTools"`, `"m_mapAppMappings"`).
  - `CWebUIJobDispatcher::BDispatchMessage`: string `"no handler for message: %s"`;
    `CWebUITransport::RecvPkt`: string `"CWebUITransport::RecvPkt"`;
    `CWebUITransport::ThreadedBroadcastNotification`: string `"ThreadedBroadcastNotification"`.
  - `TerminateProcessByPid`: string `"m_eCurStep >= k_EStepKillSoft && m_eCurStep <= k_EStepDone"`
    (`processkill.cpp`) -> `bl` to step function -> `mov w8, #0x7d0` (`2000` ms) -> `b` tail-call to
    `TerminateProcessByPid(pid)`.
- `CompatManager` protobuf wire schema (from `steamui/sp.js` module `36581`):
  - `CMsgCompatManagerTool`: `1=name(str)`, `2=display_name(str)`, `3=is_default(bool)`, `4=is_active(bool)`,
    `5=is_legacy(bool)`, `6=is_incompatible(bool)`.
  - `CMsgCompatManagerAlias`: `1=alias(str)`, `2=display_name(str)`, `3=current_tool_name(str)`.
  - `CCompatManager_GetCompatTools_Request`: `1=appid(uint32)`.
  - `CCompatManager_GetCompatTools_Response`: `1=tools(repeated msg)`, `2=aliases(repeated msg)`,
    `3=selected_tool_identifier(str)`, `4=default_tool_identifier(str)`.
  - `CCompatManager_SpecifyCompatTool_Request`: `1=appid(uint32)`, `2=tool_name(str)`.
  - `CCompatManager_SpecifyCompatTool_Response`: empty.
  - `CompatManager.NotifyStateChanged#1`: empty notification.
- Status file retention: `steam-status.jsonl` is appended across normal Steam starts and truncated only when it exceeds
  64 KiB, preserving `lsteamclient` `missing_interface` events for games running across a Steam restart; the `GluonCore`
  reader resets its state at the latest `steam_osx` `start` event.
- Unvalidated Steam build policy: when no validated `<anchors_dir>/<steam_build>.json` file is present,
  `spawn_filter` still runs, while `compat_enable`, `oslist_override`, `compat_webui`, `terminate_fallback`, and
  `webpatch` refuse to install hooks and write `"state":"failed"`, `"detail":"unvalidated steam build"` (no
  defaults are embedded in C code).
- `steamui` JS compatibility UI gates (measured in `steamui/sp.js`; module `6739` in `library.js` exports `CI`
  which returns `PLATFORM=="linux"`):
  - `#AppProperties_CompatibilityPage` (2 sites: shortcut and normal app properties), guarded by
    `(0,<mod>.<fn>)()&&`.
  - `#Settings_Page_Compatibility` (1 site), guarded by `visible:<id>&&(0,<mod>.<fn>)()`.
  - `#Settings_SteamPlay_SteamPlay` (1 site), guarded by `return(0,<mod>.<fn>)()?`.

## lsteamclient macOS requirements (phase 1)

### Upstream Proton check

Verified on `ValveSoftware/Proton` GitHub branches `experimental_10.0`, `experimental_11.0` (HEAD
`9b2d233cff80`, 2026-12-03), and `bleeding-edge` (HEAD `170de4f3b51d`, 2026-12-06): `lsteamclient/Makefile.in`
wraps only `SteamNetworkingSocketsSerialized002` and `003`, and `lsteamclient/steamworks_sdk_165/` has no
`isteamnetworkingsocketsserialized.h`. Meanwhile macOS `steamclient.dylib` (build `1794536281`) exports
`SteamNetworkingSocketsSerialized001` through `SteamNetworkingSocketsSerialized005`. Therefore phase 1 still
requires the `ISteamNetworkingSocketsSerialized005` binding patch.

Measured `SteamNetworkingSocketsSerialized005` vtable on `steamclient.dylib` (build `1794536281`, `x86_64`
slice, via `lldb` disassembly of `CAdapterSteamNetworkingSocketSerialized005` vtable at `0x18abfe8` and
`strings` around `IClientNetworkingSocketsSerializedMap`): 11 slots total. Slots 0–7 match Proton's
`SteamNetworkingSocketsSerialized003` (`SendP2PRendezvous`, `SendP2PConnectionFailure`, `GetCertAsync`,
`GetNetworkConfigJSON`, `CacheRelayTicket`, `GetCachedRelayTicketCount`, `GetCachedRelayTicket`,
`PostConnectionStateMsg`); slots 8–10 add `bool GetSTUNServer(int, char *, unsigned int)`,
`bool AllowDirectConnectToPeer(const SteamNetworkingIdentity &)`, and
`bool BeginAsyncRequestFakeIP(int)`.

### Pinning and required behavioral patches

Proton's `lsteamclient` source (commit `164e0ccd2ea2b1ec2e5d08dc97f65b184c2539ca`) shall be pinned as an
archive component in `sbom.cdx.json` and fetched/verified via `scripts/deps.sh`. The patch series under
`patches/lsteamclient/` (one patch per behavior, each with a header explaining what and why) must provide:

1. 64-bit `steamclient64.dll` lookup and 64-bit vtable handling: 64-bit games load `steamclient64.dll` rather
   than `steamclient.dll`, so module lookup must check `steamclient64.dll` as well as `steamclient.dll`, and
   64-bit vtables must remain usable without relying on 32-bit in-DLL vtable relocation.
2. Optional interface-check symbols: upstream Proton already loads
   `$STEAM_COMPAT_CLIENT_INSTALL_PATH/steamclient.dylib` on macOS (falling back to `dlopen("steamclient.dylib")`
   via `DYLD` search paths). Because macOS `steamclient.dylib` does not export `Steam_IsKnownInterface` or
   `Steam_NotifyMissingInterface`, `lsteamclient` must treat both symbols as optional at load time (defaulting
   `IsKnownInterface` to true and `NotifyMissingInterface` to a no-op when absent).
3. macOS Steam Input keycode mapping: provide a macOS implementation of native keycode conversion (no X11
   keysym table on macOS; return `0`).
4. Overlay loading and activation callback: on macOS initialization, load `GLUON_OVERLAY_SHIM` (if set) and
   the colon-separated libraries in `STEAM_DYLD_INSERT_LIBRARIES` unless already loaded, invoke
   `gluon_overlay_shim_install`, and forward `GameOverlayActivated_t` (`0x14b`) state changes to
   `gluon_overlay_shim_set_active`.
5. Build compatibility and path conversion safety: build cleanly against Wine headers on macOS (avoiding
   `min`/`max` macro collisions with C++ `std::max`), and ensure DOS-to-Unix path, URL, and 32-bit path-array
   conversions handle null inputs, non-`file://` URLs, multibyte lengths, output buffer bounds, and Wine
   `ntdll` buffer ownership without leaks, double-frees, or mismatched deallocation.
6. `ISteamNetworkingSocketsSerialized005` binding: add the interface header and generated/manual wrapper for
   `SteamNetworkingSocketsSerialized005`.
7. Missing-interface reporting and status file: when a game requests an interface version `lsteamclient` does
   not wrap (the path ending in `Steam_NotifyMissingInterface`), report each interface at most once per
   process by writing `gluon: steam: missing interface <name> (appid <id>)` to stderr (`<id>` from
   `SteamAppId`, or `unknown` if unset) and, if `GLUON_STEAM_STATUS_FILE` is set (default
   `<app support>/steam-status.jsonl`, set by the launcher), appending one JSON line via `O_APPEND` and a
   single `write()` call (ignoring errors so the game is never affected):
   `{"source":"lsteamclient","event":"missing_interface","interface":"<name>","appid":"<id>","time":"<ISO-8601 UTC>"}`.
   Both `lsteamclient` and the phase 3 enabler write to this status file, and `lsteamclient` still forwards to
   `Steam_NotifyMissingInterface` when exported.

## Overlay shim requirements (phase 2)

### Public contract

- Universal (`arm64` + `x86_64`) dylib: `dist/gluon/lib/libgluon_overlay_shim.dylib`.
- Launcher (`EnvBuilder`) sets `GLUON_OVERLAY_SHIM=<lib>/libgluon_overlay_shim.dylib` when
  `STEAM_DYLD_INSERT_LIBRARIES` is non-empty and `GLUON_NO_OVERLAY_SHIM` is unset/empty (honoring
  `settings.json`'s `overlayShim` toggle).
- Exported C symbols called by `lsteamclient`: `gluon_overlay_shim_install(void)` and
  `gluon_overlay_shim_set_active(int active)`.

### Required observable behaviors

1. Metal 4 to Metal 3 present bridging: D3DMetal 4 commits frames via `MTL4CommandQueue signalDrawable:` /
   `[drawable present]`, whereas Valve's `gameoverlayrenderer.dylib` swizzles Metal 3 `presentDrawable:`.
   Bridge `signalDrawable:` to a Metal 3 `presentDrawable:` synchronized with a shared event so the overlay
   receives and composites onto D3DMetal 4 frames.
2. HDR and pixel-format pipeline variants: support `RGBA8Unorm` (70), `BGRA8Unorm` (80),
   `BGRA8Unorm_sRGB` (81), `RGB10A2Unorm` (90), `BGR10A2Unorm` (94), and `RGBA16Float` (115) drawables by
   creating and caching matching overlay render pipeline state variants.
3. Late-loaded overlay interpose and OpenGL present routing: apply `gameoverlayrenderer.dylib`'s
   `__DATA,__interpose` hooks when loaded after process startup via `dlopen`, and hook
   `NSOpenGLContext flushBuffer` so OpenGL (`wined3d`) presents reach the overlay.
4. Input blocking while overlay is open: block game mouse and keyboard input from reaching the Wine window
   while `gluon_overlay_shim_set_active(1)` is active, restoring input on `gluon_overlay_shim_set_active(0)`.
5. Graceful degradation: missing Metal 4 classes, missing overlay symbols, or unsupported formats must log and
   degrade without crashing the game.
6. `components/overlay-glfix` packaging (decided): [ADR 0027](adr/0027-own-overlay-shim.md) keeps
   `components/overlay-glfix` as a separate library (`libgluon_overlay_glfix.dylib`) so `GLUON_OVERLAY_GLFIX=0`
   remains an independent opt-out.

### Measured overlay interfaces (build `1794536281`)

Measured on `gameoverlayrenderer.dylib` (Steam build `1794536281`, universal `x86_64` + `arm64`, via
`dyld_info -fixups`, `otool -ov`, `strings`, and live `dlopen` probes on macOS 27 / Apple Silicon):

- `__DATA,__interpose` contains 15 entries (240 bytes): `_CGLFlushDrawable`, `_glSwapAPPLE`, `_CGLChoosePixelFormat`,
  `_CGAssociateMouseAndMouseCursorPosition`, `_CGCursorIsVisible`, `_CGDisplayHideCursor`, `_CGDisplayShowCursor`,
  `_CGWarpMouseCursorPosition`, `_CGGetLastMouseDelta`, `_CGDisplayMoveCursorToPoint`, `_InitCursor`, `_HideCursor`,
  `_ShowCursor`, `_CFRunLoopRun`, and `_CFRunLoopRunInMode`.
- Objective-C hooks: `NSApplication (SteamMetalHook)` swizzles `-[NSApplication init]` (`steammetalhook_init`, which
  installs Metal 3 swizzles on `CAMetalLayer.nextDrawable` and `MTLCommandBuffer` `presentDrawable:*`,
  `addScheduledHandler:`, `commit`) and `nextEventMatchingMask:untilDate:inMode:dequeue:`. When
  `gameoverlayrenderer.dylib` is `dlopen`'d after `NSApplication` is already initialized, `steammetalhook_init` has
  not run yet, so `steamoverlay_presentDrawable:` is absent until triggered.
- Overlay Metal shaders compiled from inline source (`newLibraryWithSource:options:error:`): `steamoverlay_vs`,
  `steamoverlay_update_ps`, `steamoverlay_update_ps_hdr10`, `steamoverlay_update_ps_hdr10_pq`, and
  `steamoverlay_nocolor_ps`. `CMetalDeviceCache` caches `updatePipeline`, `updatePipelineBGRA8`,
  `updatePipelineBGR10A2`, and `updatePipelineRGBA16Float`.
- Overlay Metal call order (verified in `gameoverlayrenderer.dylib` arm64): `presentDrawable:` (`0x12510..0x12530`)
  first calls `0x12a90` (`CMetalDeviceCache` lookup/init), which compiles `steamoverlay_*` (`0x12c24`) and creates all
  four overlay PSOs (`0x12e38`, `0x12e64`, `0x12e90`, `0x12ef8`) before returning; only then does `0x17b00` open
  overlay render command encoders (`0x13ee8`, `0x14320`), bind overlay PSOs (`0x13310`, `0x13afc`, `0x14354`), and
  call `endEncoding` (`0x13fb0`, `0x1439c`, `0x143c8`). Thus no overlay encoder is open before the first overlay PSO
  is created.
- Runtime Metal 4 class on Apple Silicon: concrete `MTL4CommandQueue` inherits from `IOGPUMetal4CommandQueue` ->
  `_MTL4CommandQueue` and implements `signalDrawable:` and `signalEvent:value:`.
- Wine (`winemac.drv/cocoa_app.m`) pulls events via `[NSApp nextEventMatchingMask:...]` (where
  `gameoverlayrenderer.dylib` reads overlay input) and dispatches them via `-[WineApplication sendEvent:]`, and
  presents OpenGL via `-[NSOpenGLContext flushBuffer]` (`cocoa_opengl.m`).

## Measurements (ablation runs)

Provenance note: `notproton.log`, `compat_log.txt`, and `ps` outputs record which hooks were disabled, which
signature database loaded (`1790904859.json` on build `1794536281`), which WebUI routes registered, and
whether `DYLD_INSERT_LIBRARIES` leaked into child processes. Interactive UI outcomes in Run A (Settings ->
Compatibility, Properties -> Compatibility picker, Windows-only Install button, Shift+Tab overlay, and Stop
button) were observed directly in Steam's UI during the session.

| Hook / label (`NOTPROTON_DISABLE`) | Run | Observed result when disabled | Verdict |
|---|---|---|---|
| `CCompatManager::Init` | Run A | All 4 interactive UI/launch flows worked normally. | Excluded |
| `CCompatManager::FindToolForTargetApp` | Run A | Worked normally; Gluon uses explicit `config.vdf` mappings. | Excluded |
| `CCompatManager::WindowsOnlyLookup` | Run A | Worked normally; Gluon does not map non-Steam `.exe` shortcuts. | Excluded |
| `CCompatManager::ResolveCompatToolForApp.local_redirect` | Run A | Worked normally; `gluon_proton` is registered locally in `compatibilitytools.d`. | Excluded |
| `CDRM::RequestCustomBinary`, `CClientDRMDownloadJob::ExtractGUIDsFromFile`, `CDRM::OnDRMDownloadJobFinish`, `CWorkItemFunctionCall::ThreadProcess` | Run A | Worked normally; CEG DRM interception is out of scope. | Excluded |
| `shortcut-exe`, `shortcut-icon`, `shortcut-bundle-icon` | Run A | Worked normally; Gluon does not create macOS `.app` desktop shortcuts. | Excluded |
| `activate` | Run A | Worked normally; focus-stealing workaround not needed. | Excluded |
| `CCompatManager::BIsCompatibilityToolEnabled` | Run B | `steamclient.dylib`'s internal enabled flag starts at `0` on macOS (`first enabled query, the flag was 0`). | Required |
| `CCompatManager::GetOSListOverrideForApp.oslist_gate` | Run C | Mapped installed games still launch, but uninstalled Windows-only games fail the platform gate ("Available for Windows"). | Required |
| `CWebUITransport::RouteLookup` | Run D | `CompatManager.GetCompatTools#1` and `SpecifyCompatTool#1` are not served; picker cannot populate. | Required |
| `CCompatManager::InternalSpecifyCompatTool` | Run E | `CompatManager.NotifyStateChanged#1` is not emitted on mapping changes. | Required |
| `CAppManager::TerminateProcessByPid` | Run F | Hook disabled in Run F (`notproton.log`); Steam's Stop action needs a `SIGTERM` fallback to terminate non-bundled Wine/launcher processes. | Required |
| `launch` | Run G + launch test | Bare `VAR=val %command%` fails with `AppError_46` / OS Error 260 (`"Failed to spawn process"`); `/usr/bin/env VAR=val %command%` works without an enabler hook. | Excluded |
| `spawn` | Run H | `ps eww` on `gluon waitforexitandrun` confirmed `DYLD_INSERT_LIBRARIES=.../libgluon_enabler.dylib` leaked into the child process. | Required |
| `webpatch` (`open`/`openat`/`fopen` interpose) | Runs A–H | Required in main `Steam Helper` so `steamui` compatibility UI gates are enabled in memory. | Required |

## Validation procedure

Live Steam validation runs must follow these rules so leftover processes or wrong frontmost targets do not invalidate overlay or lifecycle results:

1. **Pre-run, inter-game, and post-run process cleanup:** before starting a validation run, between games, and after restoring Steam, check and terminate every Wine-side and game process — `Z:\...\.exe`, `steamapps/common/...`, `dist/gluon/(gluon|bin/wine)`, `wineserver`, `C:\windows\*`, and `gluon_bridge.exe` — and verify zero leftovers with:

   ```bash
   ps -axo pid,ppid,command | grep -Ei 'wineserver|C:\\windows|Z:\\.*\\|steamapps/common/|dist/gluon/(gluon|bin/wine)|gluon_bridge\.exe' | grep -v grep
   ```

   This command must produce no output. After quitting Steam, also verify `steam_osx` and `Steam Helper` have exited.
2. **Frontmost window-owner identification:** when activating a game before sending Shift+Tab for overlay checks, bring the window-owning Wine process (`Z:\...\<game>.exe`, e.g. `Z:\...\HogwartsLegacy.exe`) to the front, **not** the `/Users/.../steamapps/common/...` launcher-side process, and confirm that PID owns an on-screen window before sending Shift+Tab.
3. **Steam state snapshot and restore:** snapshot `~/Library/Application Support/Steam/config/config.vdf`, `~/Library/Application Support/Steam/compatibilitytools.d/`, `/Applications/Steam.app/Contents/Info.plist`, and `~/Library/Application Support/gluon/` before validation, and restore them exactly afterward.
