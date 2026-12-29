# Architecture Decision Records

These records explain **why** Gluon is built the way it is. Each one captures the context, the options that were
considered, the decision and its consequences, in [MADR](https://adr.github.io/madr/) form. Read the relevant ones
before changing a core choice.

Rules (also in [CONTRIBUTING.md](../../CONTRIBUTING.md#architecture-decision-records)):

- A significant decision change needs a **new** ADR: copy [template.md](template.md), take the next number, and mark the
  old one `Superseded by NNNN` (if replaced) or `Amended by NNNN` (if still in force with specific parts updated).
- Status vocabulary: `Proposed`, `Accepted`, `Amended by NNNN` (still in force, with specific clauses updated by ADR
  `NNNN`), `Superseded by NNNN` (replaced by ADR `NNNN`).
- Never rewrite an accepted ADR; only its status line and links may change.

| # | Title | Status | Date |
|---|---|---|---|
| [0001](0001-project-scope-and-naming.md) | Project scope, reuse of existing work and naming | Accepted | 2026-11-29 |
| [0002](0002-upstream-wine-11-as-wine-base.md) | Upstream Wine 11 with rebased Proton patches as the Wine base | Superseded by 0009 | 2026-11-29 |
| [0003](0003-pin-dependencies-in-deps-lock.md) | Pin dependencies in a custom `deps.lock` file | Superseded by 0020 | 2026-11-29 |
| [0004](0004-python-launcher-with-embedded-python.md) | Python launcher with an embedded CPython | Superseded by 0019 | 2026-11-29 |
| [0005](0005-rosetta-2-for-x86-translation.md) | Rosetta 2 for x86 translation, FEX as a future option | Amended by 0056 | 2026-11-29 |
| [0006](0006-graphics-backend-per-direct3d-api.md) | One graphics backend per Direct3D version | Accepted | 2026-11-29 |
| 0007 | *Number unused; see [0032](0032-gptk-import-only-no-redistribution.md)* | — | — |
| [0008](0008-steam-integration-via-external-enabler-and-lsteamclient.md) | Steam integration with an external enabler, lsteamclient and a bridge | Superseded by 0026, 0028 | 2026-11-29 |
| [0009](0009-codeweavers-lgpl-wine-as-wine-base.md) | CodeWeavers' LGPL Wine source as the default Wine base | Amended by 0056 | 2026-11-29 |
| [0010](0010-msync-on-by-default.md) | msync enabled by default | Accepted | 2026-11-29 |
| [0011](0011-license-gpl-3-or-later.md) | License: GPL-3.0-or-later, bundled components keep theirs | Amended by 0033 | 2026-11-29 |
| [0012](0012-per-game-quirks-and-automatic-d3d12-detection.md) | Per-game quirks in code and automatic D3D12 detection | Amended by 0041 | 2026-11-29 |
| [0013](0013-internal-tool-id-gluon-proton.md) | Internal compatibility tool id `gluon_proton` | Amended by 0036 | 2026-11-29 |
| [0014](0014-prefix-profile-layout-and-steam-registry-keys.md) | Prefix profile layout (real `crossover`, `steamuser` link) and Steam registry keys | Amended by 0039, 0040 | 2026-11-29 |
| [0015](0015-steam-overlay-shim-and-gl-fix.md) | Steam overlay: external shim plus Gluon's OpenGL fix | Superseded by 0027 | 2026-11-29 |
| [0016](0016-cli-setup-wizard.md) | Interactive CLI setup wizard (`gluon-cli`) | Superseded by 0017 | 2026-11-29 |
| [0017](0017-swiftui-setup-app-distributed-as-dmg.md) | SwiftUI setup app distributed as a DMG with the runtime bundled | Amended by 0035, 0057 | 2026-11-30 |
| [0018](0018-ad-hoc-signed-not-notarized.md) | Ad-hoc signed, not notarized | Superseded by 0023 | 2026-11-30 |
| [0019](0019-swift-only-launcher.md) | Swift-only launcher; Python retired | Accepted | 2026-11-30 |
| [0020](0020-pin-dependencies-with-submodules-and-sbom.md) | Pin dependencies with git submodules and a CycloneDX SBOM | Accepted | 2026-11-30 |
| [0021](0021-content-addressed-prebuilt-runtime.md) | Content-addressed prebuilt runtime published as GitHub pre-releases | Amended by 0035, 0057, 0063 | 2026-11-30 |
| [0022](0022-setup-steps-native-in-swift.md) | Setup steps native in Swift (one `SteamSetup` component) | Amended by 0036 | 2026-12-01 |
| [0023](0023-developer-id-signed-and-notarized.md) | Developer ID signed and notarized | Amended by 0057 | 2026-12-05 |
| [0024](0024-layered-source-layout.md) | Layered source layout for the Swift packages and the Bash scripts | Accepted | 2026-12-05 |
| [0025](0025-own-steam-integration.md) | Gluon's own Steam integration (enabler, overlay shim, lsteamclient patches) | Accepted | 2026-12-06 |
| [0026](0026-own-lsteamclient-patches.md) | Own lsteamclient patch series and SBOM pin | Amended by 0035, 0040, 0051 | 2026-12-06 |
| [0027](0027-own-overlay-shim.md) | Own overlay shim and keeping overlay-glfix separate | Amended by 0051 | 2026-12-06 |
| [0028](0028-own-enabler.md) | Own enabler (`components/enabler`) | Amended by 0035, 0036, 0055, 0058, 0075 | 2026-12-06 |
| [0029](0029-steam-integration-hardening-and-guardrails.md) | Steam integration hardening and guardrails | Superseded by 0035 | 2026-12-07 |
| [0030](0030-lint-rule-conflicts-and-pinned-ci-tools.md) | Lint rule conflicts and pinned CI tools | Superseded by 0035 | 2026-12-07 |
| [0031](0031-lossy-utf8-helper-and-unified-lint-tools.md) | LossyUTF8 helper and unified local/CI lint tools | Superseded by 0035 | 2026-12-07 |
| [0032](0032-gptk-import-only-no-redistribution.md) | Apple Game Porting Toolkit (D3DMetal) is never redistributed | Accepted | 2026-12-07 |
| [0033](0033-lsteamclient-redistribution-and-licensing.md) | Distribute compiled lsteamclient under Steamworks SDK and LGPL terms | Amended by 0040 | 2026-12-07 |
| [0034](0034-steam-integration-updates-and-amendments.md) | Steam integration updates and historical ADR amendments | Superseded by 0035 | 2026-12-07 |
| [0035](0035-steam-build-data-and-repository-checks.md) | Steam build data in anchor files, and what the repository checks enforce | Amended by 0058, 0060, 0065, 0075 | 2026-12-07 |
| [0036](0036-no-migration-from-pre-release-installs.md) | No migration from pre-release installs | Accepted | 2026-12-09 |
| [0037](0037-ship-wine-mono.md) | Ship Wine Mono in the runtime | Amended by 0043 | 2026-12-11 |
| [0038](0038-ship-freetype-and-wine-fonts.md) | Ship FreeType and Wine's fonts | Accepted | 2026-12-11 |
| [0039](0039-valve-legacycompat-files-fetched-from-valve.md) | Valve's legacycompat files are fetched from Valve onto the user's Mac | Amended by 0040, 0055 | 2026-12-11 |
| [0040](0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md) | Valve's steamclient DLLs are the loaded modules and lsteamclient runs behind them | Accepted | 2026-12-11 |
| [0041](0041-d3d12-from-the-game-command-line.md) | D3D12 detection reads the game's command line | Accepted | 2026-12-11 |
| [0042](0042-gptk-routing-falls-back-to-dxmt-for-32-bit-processes.md) | D3DMetal routing falls back to DXMT for 32-bit processes | Accepted | 2026-12-12 |
| [0043](0043-ship-wine-gecko.md) | Ship Wine Gecko in the runtime | Accepted | 2026-12-12 |
| [0044](0044-build-wine-pe-code-with-sse-math.md) | Build Wine's Windows code with SSE math | Accepted | 2026-12-12 |
| [0045](0045-emulate-display-mode-changes.md) | Emulate display mode changes in every prefix | Accepted | 2026-12-12 |
| [0046](0046-ship-gstreamer-media-backend.md) | Ship a GStreamer media backend | Accepted | 2026-12-12 |
| [0047](0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md) | Keep DXMT's placed memory out of Wine's executable pages | Accepted | 2026-12-12 |
| [0048](0048-directx-fallback-for-multi-api-games.md) | Lower DirectX path for games that ship more than one | Amended by 0057 | 2026-12-12 |
| [0049](0049-no-wine-crash-dialog.md) | Do not open Wine's crash dialog, and keep winedbg's backtrace | Accepted | 2026-12-12 |
| [0050](0050-truncate-wine-debug-messages.md) | Truncate Wine debug messages instead of aborting | Accepted | 2026-12-12 |
| [0051](0051-load-the-overlay-in-the-game-process.md) | Load the Steam overlay in the game's process, with or without Steamworks | Accepted | 2026-12-12 |
| [0052](0052-reuse-builds-across-worktrees.md) | Reuse builds across git worktrees, and ccache when installed | Accepted | 2026-12-12 |
| [0053](0053-game-drive-s-like-proton.md) | Game drive S: like Proton | Accepted | 2026-12-13 |
| [0054](0054-bridge-stays-until-every-game-process-exits.md) | The bridge stays until every game process has exited | Accepted | 2026-12-13 |
| [0055](0055-run-steams-ceg-steps-like-steam-for-linux.md) | Run Steam's CEG steps for Windows games the way Steam for Linux does | Accepted | 2026-12-13 |
| [0056](0056-native-arm64-variant-with-fex.md) | Native arm64 Wine variant with ARM64EC and FEX | Proposed | 2026-12-14 |
| [0057](0057-downloaded-runtimes-and-per-game-variant.md) | Downloaded runtimes, one Steam tool and a Wine variant per game | Proposed | 2026-12-14 |
| [0058](0058-steam-build-identified-by-steamclient-uuid.md) | The Steam build is identified by steamclient.dylib, and code-visible values are read from the code | Proposed, amended by 0075 | 2026-12-17 |
| [0059](0059-dxmt-surface-follows-the-window-on-arm64.md) | The surface DXMT presents into follows its window on the arm64 variant | Accepted | 2026-12-17 |
| [0060](0060-build-dxmt-from-source.md) | Build DXMT from source | Accepted | 2026-12-18 |
| [0061](0061-report-arm64-id-registers-on-macos.md) | Report the ARM64 ID registers on macOS so FEX uses the host's atomics | Accepted | 2026-12-18 |
| 0062 | *Number unused; see [0063](0063-app-release-builds-no-runtime.md)* | — | — |
| [0063](0063-app-release-builds-no-runtime.md) | The app release builds no runtime | Accepted | 2026-12-19 |
| [0064](0064-mac-builds-that-cannot-run-do-not-count-as-native.md) | A Mac build that cannot run on this macOS does not count as native | Proposed | 2026-12-19 |
| [0065](0065-find-steamui-scripts-by-content.md) | Steam's UI scripts are found by content, and a gate may be a call of an imported function | Proposed | 2026-12-20 |
| [0066](0066-per-program-fex-options-from-quirks.md) | Per-program FEX options come from the quirk table | Proposed | 2026-12-20 |
| [0067](0067-dxmt-swapchains-on-windows-of-another-process.md) | DXMT swapchains on windows of another process, through winemac escapes | Proposed | 2026-12-20 |
| [0068](0068-derive-tray-icon-double-clicks-from-timing.md) | Tray icon double clicks are derived from click timing | Proposed | 2026-12-20 |
| [0069](0069-open-another-program-in-a-games-windows.md) | Gluon.app opens another program in a game's Windows | Proposed | 2026-12-20 |
| [0070](0070-reset-a-games-windows-to-the-trash.md) | Resetting a game's Windows moves its prefixes to the Trash | Proposed | 2026-12-20 |
| [0071](0071-per-game-tips-for-what-the-user-must-do.md) | Per-game tips for what the user must do | Proposed | 2026-12-20 |
| [0072](0072-run-steams-install-script-evaluator-from-gluons-copy.md) | Steam's install script evaluator runs from Gluon's copy of Valve's file | Proposed | 2026-12-20 |
| [0074](0074-expired-timers-wait-for-one-paint.md) | An expired timer waits for one WM_PAINT at most | Proposed | 2026-12-21 |
| [0075](0075-try-the-newest-tested-steam-build-on-any-steam.md) | The enabler tries the newest tested Steam build's anchor file on any Steam | Proposed | 2026-12-22 |
| [0076](0076-check-new-steam-builds-daily.md) | A daily workflow checks each new Steam build and proposes its anchor file | Proposed | 2026-12-22 |
| [0077](0077-an-update-sets-up-again.md) | State is not migrated between versions: an update sets up again | Proposed | 2026-12-22 |
| [0078](0078-agent-references-live-in-skills.md) | What an agent works from lives in the skills; docs/ is for people | Proposed | 2026-12-23 |
| [0079](0079-require-a-successful-prefix-boot.md) | Require a successful Wine boot before configuring a prefix | Proposed | 2026-12-28 |
