# Plan: Gluon's own Steam integration

Status: accepted ([ADR 0025](adr/0025-own-steam-integration.md)). This document is the execution plan; the decision and
its reasons are in the ADR. Update the checkboxes as phases land, and [STATUS.md](STATUS.md) when a phase changes what
ships.

## Goal

Gluon builds three pieces of its Steam integration from the `third_party/NotProton` submodule. The goal is
independence: every line Gluon ships is code Gluon owns, can change on its own schedule and maintains to the project's
standards (layered sources, tests, no Python, [ADR 0024](adr/0024-layered-source-layout.md)). When all phases are done
the submodule is removed. Users see no regression at any point: each piece is replaced only after its replacement passes
the same validation as the original.

| Piece | Today | Size today | After |
|---|---|---|---|
| Enabler (`libgluon_enabler.dylib`) | built from NotProton `dylib/` with its Makefile (and a Python code generator) | ~28,700 lines, most of it for features Gluon does not use | `components/enabler`, only the features Gluon needs |
| Overlay shim (`libgluon_overlay_shim.dylib`) | NotProton `overlay-shim/overlay_shim.m` | ~1,000 lines | `components/overlay-shim` |
| lsteamclient macOS changes | NotProton's three replacement files and `serialized005.patch`, assembled by parsing NotProton's `fetch.sh` | ~3,700 lines | Gluon's patch series on Proton's `lsteamclient`, pinned in `sbom.cdx.json` |

Not affected: `gluon_bridge.exe`, `overlay-glfix`, `lsteamclient-compat`, the launcher, the app and Dobby
(already Gluon's own submodule).

## How the new code is written

The replacements must be Gluon's own work, not ports.

1. **Behavior specification first.** Phase 0 produces `docs/STEAM-INTEGRATION-SPEC.md`: what Steam and the game need,
   in terms of observable behavior and public interfaces (Steam's files and environment variables, Steamworks and
   Proton sources, Apple frameworks, Steam's own UI behavior, log lines), measured on a real Steam. It names functions
   and data the integration has to reach, never how another project's source does it.
2. **Implementation from the specification only.** Whoever implements a phase works from the specification and public
   documentation, without reading `third_party/NotProton`. Reviews check this (no copied structure, comments or
   identifiers beyond names imposed by Steam or Apple).
3. **Same quality bar as the rest of Gluon.** Layered sources, unit tests for pure logic, fixture tests for anything
   that matches Steam binaries or UI code, `--help` and log messages in the project's style, an ADR for each
   significant choice.

## Phase 0: measure what Gluon needs (no shipped code)

- [x] Find which compatibility UI the current stable Steam client serves: the older page that calls
      `SteamClient.Apps.SpecifyCompatTool` directly, or the newer one (client 1791918634 and later) that asks the
      client's `CompatManager.GetCompatTools` and `SpecifyCompatTool` web routes, which the macOS client does not serve.
      This decides the largest work item of phase 3.
      *(Measured on build 1794536281: `steamui/sp.js` uses `CompatManager.GetCompatTools#1`, `SpecifyCompatTool#1`,
      and `NotifyStateChanged#1`.)*
- [x] With the current enabler, disable its hooks one at a time (it supports a disable list and a verbose log level)
      and record, for each hook, what breaks in Gluon's flows: the Steam Play settings section, the Compatibility tab,
      the tool in the picker, installing a Windows-only game, launching through `gluon_proton`, Steam Cloud, the
      overlay, stopping a game from Steam.
      *(Run A + Runs B–H recorded in [STEAM-INTEGRATION-SPEC.md](STEAM-INTEGRATION-SPEC.md): 13 hooks excluded,
      6 core features required; launch-options test confirmed macOS Steam needs `/usr/bin/env VAR=val %command%`, so
      no shell-wrapping enabler hook is required.)*
- [x] Record the environment Steam gives a compatibility tool (`STEAM_DYLD_INSERT_LIBRARIES`,
      `STEAM_COMPAT_CLIENT_INSTALL_PATH` and the rest) and which Steam processes need the enabler loaded.
- [x] Check whether a newer Proton commit already has the `ISteamNetworkingSocketsSerialized005` binding the macOS
      client asks for, which would remove one patch from phase 1.
      *(Checked `experimental_11.0` `9b2d233cff80` and `bleeding-edge` `170de4f3b51d`: still only `002`/`003`, so the
      patch remains required.)*
- [x] Write `docs/STEAM-INTEGRATION-SPEC.md` from these measurements and from public sources.

Exit: the specification lists the minimum feature set, each item backed by a measurement.

## Phase 1: lsteamclient patches owned by Gluon

- [x] Pin Proton's `lsteamclient` as an archive component in `sbom.cdx.json` (commit and digest, read through
      `scripts/deps.sh`), instead of reading the pins out of NotProton's `fetch.sh`.
- [x] Write Gluon's patch series under `patches/lsteamclient/`, one patch per behavior in the specification: loading
      the macOS `steamclient.dylib`, the 64-bit `steamclient64.dll` lookup, interface checks the macOS client does not
      export, macOS key codes in Steam Input, the overlay hand-off and its activation callback, the
      `Serialized005` binding if phase 0 shows it is still needed. Each patch carries a header saying what and why.
- [x] Report missing Steamworks interfaces: when a game requests an interface version `lsteamclient` does not wrap,
      write one fixed-format line to stderr (captured in `last-run.log`) and append a record to the Steam status file
      (see Phase 3, 'Steam compatibility status'). This replaces the no-op default for `Steam_NotifyMissingInterface`
      on macOS.
- [x] Rename the overlay contract to Gluon names (`GLUON_OVERLAY_SHIM` and `gluon_overlay_shim_*`), in step with
      phase 2 and with the launcher (`EnvKey`, `EnvBuilder`, tests, `docs/CONFIGURATION.md`).
      *(Phase 1 `lsteamclient` accepted both; phase 2 flipped the launcher, shim, and patch `0004` to Gluon names.)*
- [x] Rewrite `scripts/prepare-lsteamclient.sh` to fetch, verify and patch, with no dependency on the submodule.
- [x] Validate: `smoke.sh`; through Steam, Steamworks initialisation, achievements, Steam Cloud download and upload
      (The Witcher 3), overlay on a D3D11 and a D3D12 title.
      *(Steam build 1794536281, try-out mode: `smoke.sh` 4 PASS; stats schema and `RequestUserStats` for 292030 and
      424840 in `stats_log.txt`; Cloud download at launch and upload at exit for 292030 in `cloud_log.txt`; Shift+Tab
      overlay drawn on Little Nightmares (D3D11) and The Witcher 3 (D3D12), input blocked and released; no
      missing-interface report.)*

Licensing: Proton's `lsteamclient` is under Valve's Steamworks SDK license. It stays fetched and built on the build
machine and is never committed; Gluon's patches only describe changes to it, as today.

## Phase 2: Gluon's overlay shim

- [x] `components/overlay-shim` (Objective-C, universal arm64 and x86_64), from the specification: lets Steam's overlay
      see frames presented through Metal 4 command queues (D3DMetal 4) and HDR drawables, routes OpenGL presents to the
      overlay, applies the overlay's interposes when it is loaded late, and blocks game input while the overlay is open.
- [x] Decide in the phase's ADR whether `overlay-glfix` merges into it (one overlay component instead of two).
      *([ADR 0027](adr/0027-own-overlay-shim.md): keep `components/overlay-glfix` separate.)*
- [x] Unit tests for the pure parts (format and pipeline variant selection, event filtering).
- [x] Validate: overlay and FPS counter on The Witcher 3 (D3D12), Hogwarts Legacy (HDR), Little Nightmares (D3D11),
      Guacamelee (OpenGL); Shift+Tab blocks and releases input; the ~16% overlay cost on Little Nightmares does not
      grow.
      *(Steam build 1794536281, try-out mode: `swift test` 58 passed, `smoke.sh` 5 PASS including overlay-shim unit
      tests, `deps.sh check` OK; Shift+Tab overlay rendered on screenshots with `active=1 (input blocked)` /
      `active=0 (input released)` in `last-run.log` and no crash on 292030, 990080, 424840, 275390; Little
      Nightmares `bench.sh` A/B: 80.4 fps with shim vs 86.1 fps with `GLUON_NO_OVERLAY_SHIM=1`, 6.6% cost.)*

## Phase 3: Gluon's enabler

- [x] `components/enabler` (C with Dobby, arm64), only the feature set from phase 0. Expected core: keep Steam Play
      enabled, make Windows-only games installable, show the Steam Play settings and Compatibility tab in Steam's UI,
      serve the compatibility routes if the newer UI needs them, keep `DYLD_INSERT_LIBRARIES` and
      `STEAM_DYLD_INSERT_LIBRARIES` correct for the processes Steam starts.
- [x] Design for Steam updates:
  - Each feature degrades on its own. A Steam change that breaks one feature does not turn the others off.
  - Failures are visible. The enabler writes its state to a file that Gluon.app reads, so the app can say "Steam
    updated in a way Gluon does not support yet" instead of the tool silently missing from the picker.
  - Code locations come from anchors (strings, RTTI names, call relations) before raw byte patterns. The anchor
    database is Gluon's own, under `~/Library/Application Support/gluon/`, with fixture tests per Steam build.
  - UI text patches are tested against fixtures from each supported Steam build.
- [x] Steam compatibility status in Gluon.app:
  - one status file under the app support folder (honouring `GLUON_APP_SUPPORT`), written by the enabler
    (per-feature state and the Steam build) and by `lsteamclient` (missing interfaces with app id);
  - `Gluon.app` Home shows one notice built from both sources: what stopped working, for which game, the installed
    Steam build and the build Gluon was validated on, and that a Gluon update is needed;
  - Gluon records the Steam build it was validated on (today `1794536281`) in one place in the code.
- [x] Optional developer script: list the Steamworks interface versions exported by the installed `steamclient.dylib`
      and compare them with the versions `lsteamclient` wraps.
- [x] No Python and no code generators outside Swift or shell.
- [x] Update `SteamSetup` (install, try-out and uninstall flows, the signatures destination). On upgrade, remove only
      the signature files Gluon copied into `~/Library/Application Support/notproton/`, matched by name and content, and
      never anything else in that folder.
- [ ] Validate: both Steam modes (try-out injection and the installed enabler, then uninstall restoring `Info.plist`
      byte for byte), the picker, the three reference games, a Steam client update, the App Management prompt on a
      clean account.
      *(Steam build `1794536281`: `swift test` 58 launcher / 56 app passed, `smoke.sh` 6 PASS including `enabler unit
      tests`, `deps.sh check` OK; try-out mode and installed mode both logged all 6 features `"ok"`, `gluon_proton`
      appeared in Settings > Compatibility and Game Properties > Compatibility, uninstall restored `Info.plist`
      byte-identical SHA-256 `32c53f9d...` with no enabler left in `Steam.app`; Little Nightmares `424840`, Guacamelee
      `275390`, and The Witcher 3 `292030` launched through Steam with overlay shim + AutoCloud sync and no
      `DYLD_INSERT_LIBRARIES` leak; broken anchor test logged `terminate_fallback` `"failed"` and showed the Home
      notice in `Gluon.app`. Pending user actions in `STATUS.md`: real Steam client update, App Management prompt on a
      clean macOS account, interactive Stop button in Steam UI.)*

## Phase 4: remove the submodule

- [ ] Remove `third_party/NotProton` from `.gitmodules` and `sbom.cdx.json`; update `scripts/runtime-hash.sh` and
      `scripts/runtime-artifact.sh` inputs and bump `RUNTIME_FORMAT`.
- [ ] Build Dobby directly from `third_party/dobby` (no symlink into another tree).
- [ ] Update `docs/ARCHITECTURE.md`, `docs/LICENSES.md`, `docs/CONFIGURATION.md`, `docs/BUILDING.md`, `AGENTS.md` and
      `docs/STATUS.md`; keep the README credits accurate in both languages.
- [ ] Mark ADRs 0008 and 0015 `Superseded by` the phase ADRs.

## Delivery

One pull request per phase, each releasable on its own, in the order 0, 1, 2, 3, 4. Phases 1 and 2 can be developed in
parallel once phase 0 has produced the specification; phase 1 and 2 must land together if they rename the overlay
contract. Every phase ends with the validation listed above, recorded in its pull request.

## Risks

- **Steam updates.** The enabler depends on Steam's private code and minified UI code, whoever writes it. The design in
  phase 3 limits the damage (per-feature degradation, visible failures via the status file, fixtures) but cannot remove
  it.
- **Scope of phase 3.** If phase 0 shows the newer compatibility UI is required, serving its web routes is the largest
  single item. It is estimated after phase 0, not before.
- **Overlay and D3DMetal changes.** The overlay shim depends on how Steam's overlay hooks Metal and how D3DMetal
  presents. Apple or Valve updates can break it; the shim must fail without crashing the game.
- **lsteamclient license.** Gluon's patches modify Valve-licensed code, so they follow that code's terms; nothing
  changes in how it is distributed.
