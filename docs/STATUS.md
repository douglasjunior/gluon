# Status and roadmap

The single place for the current state of Gluon: what works, known issues, the backlog, open decisions and actions that
need the user. History lives in git; the reasons behind decisions live in [docs/adr](adr/README.md). Update this file
after every significant change and before stopping work.

## Current state

Gluon ships as `Gluon.app` in a DMG (`scripts/package-app.sh`; the `release.yml` workflow builds it and attaches it to each
published GitHub Release, Developer ID signed and notarized when the signing secrets exist, [0023](adr/0023-developer-id-signed-and-notarized.md), [RELEASING.md](RELEASING.md); `ci.yml` runs lint and the Swift tests). The app is a SwiftUI setup wizard (English and pt-BR)
with the runtime bundled ([ADR 0017](adr/0017-swiftui-setup-app-distributed-as-dmg.md)):

- Wine: CodeWeavers LGPL Wine 26.3.0 with msync ([0009](adr/0009-codeweavers-lgpl-wine-as-wine-base.md), [0010](adr/0010-msync-on-by-default.md)).
- Graphics: DXMT (D3D10/11), D3DMetal from a user-imported GPTK (D3D12), wined3d (D3D9) ([0006](adr/0006-graphics-backend-per-direct3d-api.md)).
- Steam: Gluon's own arm64 enabler (`components/enabler`, [0028](adr/0028-own-enabler.md)), `lsteamclient`
  ([0026](adr/0026-own-lsteamclient-patches.md)), `gluon_bridge.exe`, Gluon's own overlay shim
  (`components/overlay-shim`, [0027](adr/0027-own-overlay-shim.md)), and OpenGL overlay fix
  ([0027](adr/0027-own-overlay-shim.md)).
- The launcher is native Swift, no Python ([0019](adr/0019-swift-only-launcher.md)).
- The setup steps the app runs on the user's Mac (register Gluon in Steam, enabler, config.vdf, GPTK import) are native Swift in `GluonCore` (`SteamSetup`), shared by the install flow, "Open Steam" and the `gluon-setup` CLI; `scripts/install-steam.sh` and `scripts/import-gptk.sh` are shims over it ([0022](adr/0022-setup-steps-native-in-swift.md)). "Open Steam" (try-out mode) registers the tool and, if chosen, sets the default; when Steam is open it asks to quit and reopen it first. Home has a "Use Gluon for all Windows games" toggle (`SteamSetup.setGlobalDefault`; off removes only Gluon's own global default entry via `SteamCompatMap.unsetDefault`; the choice is saved at once and written to config.vdf when Steam is closed; while Steam runs Home shows "Takes effect the next time you open Steam from Gluon" with a "Restart Steam now" link, and every Open Steam applies it first). Try-out mode is offered only when `SteamSetup.canTryOut` (Steam.app not Hardened Runtime); a try-out Home whose Steam.app turned stock again asks to install.
- GPTK import only accepts Apple-signed native code (`codesign -R="anchor apple"`), so a look-alike DMG is refused. The Steam Info.plist backup is refreshed whenever the live plist is pristine (e.g. after a Steam self-update), so uninstall never restores an outdated Info.plist.
- Sources are layered ([0024](adr/0024-layered-source-layout.md)): GluonKit in `Launch/`, `Environment/`, `Prefix/`, `Steam/`, `Detection/`, `Support/`; GluonCore in `Domain/`, `System/`, `Steam/`, `GPTK/`, `CLI/`; the app UI in `App/`, `Model/`, `Views/`, `Theme/`. The Bash scripts share `scripts/lib/common.sh` and one layout (header, `set -euo pipefail`, constants, `usage()`, one function per step, `main "$@"`; `smoke.sh` and `bench.sh` omit `-e` on purpose); `gluon-setup.sh`, `install-steam.sh` and `import-gptk.sh` stay self-contained because they ship in the runtime. `lib/common.sh` is a runtime-hash input. Tests: launcher 59, app 67. Validated after the change through Steam (Guacamelee, Little Nightmares, The Witcher 3 with its `exe_replace` quirk on D3DMetal), in both Steam modes (try-out injection and the installed enabler, then uninstalled), plus `package-app.sh` (ad hoc DMG) and `smoke.sh` on the staged runtime.
- Optional dev-only variant "Gluon (Wine 11)" (`dist/gluon-wine11`, not shipped in the app): no msync, no D3DMetal.

Verified through Steam on one machine (Apple M5, macOS 27.2): Guacamelee (D3D9), Captain Spirit and Little Nightmares (D3D11),
The Witcher 3 and Hogwarts Legacy (D3D12), with Steam Cloud (download and upload) and the Steam overlay; native macOS games
(Tomb Raider) stay native with Gluon as the Steam Play default. Details: [GAMES.md](GAMES.md).

### Smoke test (`./scripts/smoke.sh`)

| Item | Result |
|---|---|
| `wine cmd /c ver` | PASS (`Microsoft Windows 10.0.19045`) |
| D3D11 via DXMT | PASS (Apple M5, feature level 11_0, pixel readback matches) |
| D3D12 via D3DMetal | PASS when GPTK is imported, SKIP otherwise |
| `lsteamclient` missing-interface report | PASS |
| `overlay-shim` unit tests | PASS |
| `enabler` unit tests | PASS |
| D3D9 / D3D11 via DXVK + KosmicKrisp, D3D12 via vkd3d-proton | SKIP (KosmicKrisp is not staged) |

## Known issues

- **Releases up to 0.1.5 are ad hoc signed** and need Open Anyway on first launch. Signing and notarization work in CI ([0023](adr/0023-developer-id-signed-and-notarized.md); the `0.1.6-rc1` manual run was accepted by `spctl` as "Notarized Developer ID"), but a signed release still needs validation of the first launch from a
  browser-downloaded (quarantined) DMG on a clean user account, including the App Management prompt the app needs to modify
  `Steam.app`.
- **Performance of heavy D3D12 titles is modest.** The Witcher 3 reaches about 45 fps on Low at 1080p with FSR Quality; Hogwarts
  Legacy about 30 to 45 fps on Low with FSR 3. Hogwarts' first launch compiles Metal pipelines for minutes with a black screen.
- **A title that uses both D3D11 and D3D12** cannot get DXMT and D3DMetal's `dxgi.dll` at the same time ([0012](adr/0012-per-game-quirks-and-automatic-d3d12-detection.md)).
- **Exclusive fullscreen loses keyboard focus under winemac** (seen in The Witcher 3); use borderless (`FullScreenMode=1`; for
  UE4 titles `FullscreenMode=1`).
- **Overlay**: Gluon's own shim (`components/overlay-shim`, `GLUON_OVERLAY_SHIM`) costs 6.6% FPS on Little Nightmares
  (`80.4` vs `86.1` fps with `GLUON_NO_OVERLAY_SHIM=1`, constant, no decay).
- **D3D9 over DXVK** is parked: DXVK on MoltenVK renders Guacamelee in grayscale ([0006](adr/0006-graphics-backend-per-direct3d-api.md)).
- **Steam Cloud uploads** rely on Steam following the symlinked path roots; verified on The Witcher 3, not documented by Valve ([0014](adr/0014-prefix-profile-layout-and-steam-registry-keys.md)).
- **Rosetta 2** is only guaranteed through macOS 27 ([0005](adr/0005-rosetta-2-for-x86-translation.md)).

## Roadmap and backlog

- **Own Steam integration** ([0025](adr/0025-own-steam-integration.md), accepted; [STEAM-INTEGRATION-PLAN.md](STEAM-INTEGRATION-PLAN.md), [STEAM-INTEGRATION-SPEC.md](STEAM-INTEGRATION-SPEC.md)): replaced the enabler, overlay shim, and `lsteamclient` changes with Gluon's own code and removed `third_party/NotProton` in phases 0–4 (`proton-lsteamclient` pinned in `sbom.cdx.json` with Gluon's patch series per [0026](adr/0026-own-lsteamclient-patches.md); universal `components/overlay-shim` + `components/overlay-glfix` per [0027](adr/0027-own-overlay-shim.md); arm64 `components/enabler` + JSON anchor DB + `steam-status.jsonl` + `Gluon.app` Home notice per [0028](adr/0028-own-enabler.md); `RUNTIME_FORMAT` bumped to `2` and Dobby built from `third_party/dobby`). Hardened in [ADR 0029](adr/0029-steam-integration-hardening-and-guardrails.md), [ADR 0030](adr/0030-lint-rule-conflicts-and-pinned-ci-tools.md), and [ADR 0031](adr/0031-lossy-utf8-helper-and-unified-lint-tools.md): full schema v2 validation with explicit `AnchorFirstErr` and `unverified_layout`, verified `CompatWebuiLoc` offsets, truthful/bounded `webpatch` status (`"pending"` at init, `"ok"` only once all required `webpatch.anchors` patch in memory, `WEBPATCH_ANCHOR_MAX = 8` enforced at load, dynamic `PatchSpan` growth, zeroed stats on `webpatch_apply` failure, `CLOCK_MONOTONIC` 5s-delayed symlink-safe/cycle-safe bounded background verifier `webpatch_verify.c` using `PATH_MAX` that reports `"failed"` only on complete scans with missing anchors and leaves transient I/O or bounded scans `"pending"`), `action_scan_window`-clamped `terminate_fallback` scan, unified single-struct hook state per enabler feature, atomic `gluon_pipeline_tracking_activate` CAS gating encoder tracking (backed by `gameoverlayrenderer.dylib` call order), `objc_hook.m` prepare-before-touch class hooking with atomic `orig_imps`, concurrent-swizzle detection at commit, `OK`/`PARTIAL`/`FAILED` outcome caching + lock-free published lookup + once-only overflow logging in `GluonClassHookTable` (never freeing or overwriting live IMPs, logging failures once, and refusing Metal 4 bridging when drawable hooking fails), `RTLD_DEFAULT` overlay callback resolution in `lsteamclient` `0004`/`0005`, `LossyUTF8` helper, `SteamCompatibilityNotice.Cause` with cause-specific EN/pt-BR copy, `pr-title.yml` PR-title check + squash-merge/ADR-status docs, and independent per-tool `scripts/fetch-lint-tools.sh` with non-strict `SKIP` degradation in `scripts/lint.sh`. Validated: `deps.sh check` (OK 9 components), `lint.sh --strict` (all PASS, 0 SKIP), `smoke.sh` (all PASS, 3 SKIP for KosmicKrisp), `swift test` (launcher & app 67 tests PASS), and Steam build `1794536281` try-out mode from zero leftover processes (6/6 enabler features `"ok"` with `webpatch` `pending` -> `ok`, `Gluon.app` Home screenshots with no notice during `pending` and after `ok`, The Witcher 3 `292030` & Hogwarts Legacy `990080` Metal 4 bridge Shift+Tab overlay screenshots with zero `objc_hook:` retry/rollback lines in `last-run.log`, Little Nightmares `424840` DXMT Shift+Tab overlay screenshot, plus scratch `GLUON_APP_SUPPORT` `webpatch` failure run transitioning `pending` -> `failed` with `Gluon.app` Home notice screenshot).
- **Docs/ADR/lint/code reconciliation & review fixes** ([ADR 0032](adr/0032-gptk-import-only-no-redistribution.md),
  [ADR 0033](adr/0033-lsteamclient-redistribution-and-licensing.md),
  [ADR 0034](adr/0034-steam-integration-updates-and-amendments.md)): added GPTK import-only ADR `0032` (replacing
  missing `0007` links), recorded compiled `lsteamclient` redistribution under Steamworks SDK + LGPL terms in `0033`
  (amending `0011`, updating `LICENSES.md` and `SOURCE.txt`), and amended `0021`/`0026`/`0028`/`0029` in `0034`.
  Removed hard-coded `webpatch` defaults (requiring `webpatch.replacement` and validated `AnchorDB`), added `arch`
  validation (`arm64`) and `orig_*` NULL guards, fixed `build.sh` `lsteamclient` patch-stamp invalidation + `0005`
  patch hunk count, synced `runtime.yml` paths, added D3D9/D3D11 fallback notices, honored `GLUON_APP_SUPPORT` for
  `last-run.log`, enforced single-type `Domain/` files + layer boundaries + `AppEnvKey` + deterministic
  `ProcessRunnerTests`, unified `objc_hook.m` chaining + `GluonClassHookRegistry` helper, switched `feat_webpatch.c`
  grace wait to `CLOCK_UPTIME_RAW`, and hardened `scripts/lint.sh` (`clang-tidy --header-filter`, `compat.c`,
  `gluon_bridge.c`, `proprietary-binaries`, `artifact-naming`, `domain-purity`, `layer-boundaries`,
  `no-scattered-env-keys`, `runtime-inputs-sync`, `docs-wrap`). Validated: `deps.sh check` (OK 9 components),
  `build.sh` (rebuilt `lsteamclient.dll` i386/x86_64 and `lsteamclient.so` after patch edits), `lint.sh --strict` (all
  PASS, 0 SKIP), `smoke.sh` (all PASS, 3 SKIP for KosmicKrisp), `swift test` (launcher 59, app 67 PASS),
  `package-app.sh --version 0.0.0-test --skip-build` (`SOURCE.txt` verified), and Steam `1794536281` try-out mode
  from zero leftovers (6/6 enabler features `"ok"`, Guacamelee `275390` and The Witcher 3 `292030` Shift+Tab overlay
  screenshots, restored cleanly with zero leftovers).
- **Round 1 review fixes (B1, B2, B3, S10, S11, N4, N6, C5):** added per-component `Makefile`s (`enabler`,
  `overlay-shim`, `overlay-glfix`, `lsteamclient-compat`, `steam-shim`) shared by `build-steam.sh`, `smoke.sh`, and
  `ci.yml` (native C/ObjC tests run on every PR; deleted `scripts/lib/enabler-sources.sh`); split C/ObjC tests onto
  `components/shared/gluon_test.h`; enforced `unverified_layout` bounds at anchor load and removed the runtime clamp;
  added `components/enabler/tools/anchor_probe.c` and [ANCHOR-MAINTENANCE.md](ANCHOR-MAINTENANCE.md); switched the
  enabler's dyld callback to `dladdr(mh)` + `atomic_bool`; rebuilt Wine automatically on `patches/wine-*/*.patch`
  stamp changes without `--clean`; fixed `0005` patch hunk header. Validated: `lint.sh --strict`, `deps.sh check`,
  `anchor_probe` on Steam build `1794536281`, `make test` across all 5 native components, `build.sh` (including patch
  stamp rebuild), `smoke.sh` (7 PASS, 3 SKIP), `swift test` (launcher & app 67 PASS), and Steam try-out mode
  (6/6 enabler features `"ok"`; game launches blocked by `KickingOtherSession` on another active device).
- Close first-run validation: browser-downloaded release DMG on a clean account (Gatekeeper, App Management prompt, GPTK import
  from the wizard, both Steam modes, Restore Steam), then tag the next release.
- D3D12 and D3D11 performance work.
- **Free D3D12 path** (vkd3d-proton on KosmicKrisp). Assessment, nothing built: the KosmicKrisp tree
  (`procrastinine/maclauncher-kosmickrisp` `01afe442`) is a Mesa build driven by a `.mjs` recipe that needs `node`, the Python
  modules `mako` and `pyyaml`, `glslangValidator`, an x86_64 `libLLVM` if the x86_64 driver links LLVM, and the Vulkan loader and
  headers. Wine must be reconfigured with an x86_64 Vulkan loader (`winevulkan` is disabled today). vkd3d-proton 3.1 then
  needs Vulkan 1.3 features that KosmicKrisp must expose; untested. Installing the missing tools needs the user's approval.
- **DXVK for D3D9** on MoltenVK or KosmicKrisp, to replace OpenGL. The prototype (CodeWeavers Wine built with Vulkan, MoltenVK
  v1.4.2, a five-line DXVK patch making `geometryShader`, `shaderCullDistance`, `depthClipEnable`, `robustBufferAccess2` and
  `nullDescriptor` optional) passes the offscreen smoke test but renders grayscale. Ideas if revisited: a D3D9 colour-readback
  test, shader dumps, DXVK-Sarek's `d3d9.splitSamplerSlots`.
- **Native arm64 + FEX-Emu** (Rosetta-free): `arm64ec` Wine, FEX, native arm64 DXMT and KosmicKrisp (`GLUON_ARCH=fex`). Not
  production-ready.
- Retina and `DXMT_METALFX_SPATIAL_SWAPCHAIN` A/B, and FPS runs with the display awake ([PERFORMANCE.md](PERFORMANCE.md)).

## Open decisions

- Whether to ship the "Gluon (Wine 11)" variant in the app (today dev-only).

## Diagnoses worth keeping

### The Witcher 3 start-up crash (prefix layout bisect)

Symptom: about two of three starts died (`Unhandled page fault ... at 00000001428104B0`, engine allocator) or froze on the first
screen (all threads suspended by the game's crash handler). A prefix copy was bisected with the game run directly with Steam's
environment and `GLUON_NO_QUIRKS=1` (OK = window presenting frames; CPU alone is not a valid check, a spinning crash handler
burns about 100%):

| `drive_c/users` layout | Result |
|---|---|
| Original (`crossover` real, `douglas` real) | OK x4 (+1 earlier) |
| `steamuser` real, `crossover`/`douglas` link to it (NotProton layout) | hang, spin, hang, spin (2/4 hang, the "OK" ones spun) |
| Real Documents/AppData plus legacy dirs on top | hang, crash |
| Legacy links merged (previous launcher) | hang (0 presents, 32 threads in `wait_suspend`) |
| Inverted: `crossover` real, `steamuser`/`douglas` link to it | OK x5 |

Conclusion: the first breaking change was making Wine's own profile a symlink. Fixed by the inverted layout
([0014](adr/0014-prefix-profile-layout-and-steam-registry-keys.md)); the earlier `retry_start` mitigation was removed.
msync, the Steam overlay and the migrated saves were ruled out in an 18-run matrix.

### D3D12 on The Witcher 3 and Hogwarts Legacy (DLL mix)

The `Unhandled page fault on execute access to 0020019008070C10` was not NVIDIA Streamline or nvapi. With the default
`GLUON_D3D11=dxmt` the prefix gets DXMT's `dxgi.dll`, while GPTK's `d3d12.dll` expects D3DMetal's own `dxgi.dll`, so a unix
dispatch pointer is NULL. A ten-line `D3D12CreateDevice` test crashes identically unless `GLUON_D3D11=d3dmetal`. Fix:
[0012](adr/0012-per-game-quirks-and-automatic-d3d12-detection.md).

### Hogwarts Legacy launch crash

Two independent causes. (1) The game queries `HKCU\Software\Valve\Steam\SteamPath` and dereferences NULL when absent (page fault
about two seconds after Play); fixed by writing `SteamPath`/`SteamExe`/`InstallPath` on every launch. (2) The DXMT/D3DMetal
`dxgi` clash above. Denuvo itself works under Wine here.

### D3D12 via D3DMetal on upstream Wine 11 (historical)

D3DMetal's PE DLLs call unix function pointers directly, which only works with CodeWeavers' macOS `%gs` model; upstream swaps
`%gs` on every syscall and faults. GPTK 3.0 also fails on upstream (`unimplemented function ntdll.dll.__wine_unix_call`). This is
the reason for [0009](adr/0009-codeweavers-lgpl-wine-as-wine-base.md).

### Steam overlay fps decay on OpenGL titles

Cause and fix in [0015](adr/0015-steam-overlay-shim-and-gl-fix.md). Minimize/restore, App Nap, msync and wined3d `csmt` were
tested and are not the cause.

## User actions

Pending actions that need the user, because they touch the host or `Steam.app`:

- **Enable Steam Play in `Steam.app` from a source build:** quit Steam (Cmd+Q), then run `./scripts/install-steam.sh` in your own
  Terminal (macOS App Management blocks background agents from modifying `/Applications/Steam.app`). Undo with
  `./scripts/install-steam.sh --uninstall-enabler`. With `Gluon.app` this is the "Install into Steam" button.
- **Optional "Gluon (Wine 11)" in the Steam picker:** `./scripts/build.sh --wine=upstream`, then
  `./scripts/install-steam.sh --with-wine11 --skip-gptk` in your own Terminal (undo with `--uninstall-wine11`).
- **DirectX 12 games:** import Apple's GPTK, with `Gluon.app` or `./scripts/import-gptk.sh --open` and
  `./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg`.
- **Phase 3 Steam validation items that cannot be automated here:** verify behavior across a real Steam client
  update, confirm the macOS App Management prompt on a clean user account, and test clicking Steam's Stop button
  directly in the UI (`SIGTERM` fallback).
- **Host tools for the free D3D12 and DXVK work** (`node`, `mako`, `pyyaml`, `glslang`, an x86_64 Vulkan loader) are not
  installed; agents must ask before installing anything.
