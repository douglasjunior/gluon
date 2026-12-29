---
name: game-compatibility
description: How to debug a Windows game under Gluon and change what the Swift launcher sets for it - backend choice, environment defaults, per-game quirks, D3D12 detection, the prefix, settings.json and launch options. Use when a game misbehaves, when adding a per-game fix, a launcher environment variable or an in-game setting, or when changing backend selection, DLL routing or prefix setup in components/launcher.
---

# Game compatibility

Owning docs: [CONFIGURATION.md](../../../docs/CONFIGURATION.md) (variables, settings, launch options),
[ARCHITECTURE.md](../../../docs/ARCHITECTURE.md) ("Graphics backends", "Tool and runtimes", "Per-game quirks"),
[GAMES.md](../../../docs/GAMES.md), CONTRIBUTING.md ("Adding a per-game quirk"), ADRs 0006, 0012 and 0014. Diagnoses are
in this skill's references: [diagnoses.md](references/diagnoses.md) (prefix, D3D12, overlay, CEG, DXMT and per-game
causes), [bioshock.md](references/bioshock.md) (BioShock, Batman: Arkham Origins, SteamStub) and
[gta-v.md](references/gta-v.md) (GTA V and IV, install scripts). The pipeline order is `EnvBuilder.build` in
`components/launcher/Sources/GluonKit/Environment/EnvBuilder.swift`; read it rather than a summary.

## Debugging a game

1. Reproduce through Steam only (AGENTS.md); a standalone run has no overlay or Steamworks.
2. Collect `last-run.log` with the launch option `/usr/bin/env GLUON_LOG=1 %command%` (the `env` form is required on
   macOS, see CONFIGURATION.md). Launcher notices (backend fallbacks, D3D12 detection, `exe_replace`, lower DirectX,
   a failed `Steam.dll` placement) start with `gluon: ` and open the log, ahead of the game output.
3. Isolate with launch options: `GLUON_NO_QUIRKS=1` (is a quirk the cause?), another `GLUON_D3D11`/`GLUON_D3D12` value,
   `GLUON_MSYNC=0`, `GLUON_NO_OVERLAY_SHIM=1`, `GLUON_OVERLAY_GLFIX=0`.
4. Check [STATUS.md](../../../docs/STATUS.md) ("Known issues") and the references above before diagnosing again. Record a
   new diagnosis in a reference; an open problem also gets a short entry under "Known issues" that links to it.

## Verifying a launcher change without Wine

- `GLUON_DRY_RUN=1` prints the final environment, command, working directory and prefix actions and changes nothing.
  Every filesystem change in the launcher must go through `Ops` so the dry run reports it
  (`LauncherTests.testDryRunNeverTouchesTheFilesystem`).
- Unit tests: `cd components/launcher && swift test`; helpers in `Tests/GluonKitTests/Support/TestSupport.swift`
  (`makeTemp`, `makeContext`).

## Adding a per-game fix

Follow CONTRIBUTING.md ("Adding a per-game quirk"). What it does not say:

- A game fix is data in `Quirks.table`; never compare an app id in `EnvBuilder` or `Launcher`. If env defaults and
  `exeReplace` cannot express it, add a data field to `AppQuirk` and one generic applier in `Quirks`, with tests.
- `EnvBuilder.tune` runs before `Quirks.applyDefaults` and quirk entries only fill unset keys, so a quirk cannot change what
  tuning already set (`WINEDEBUG`, `WINEMSYNC` on `cx`, `DXMT_LOG_LEVEL`, `DXMT_SHADER_CACHE_PATH`).
  Backend selectors and overlay switches are read later and can be set by a quirk.
- A pattern shared by many games belongs in `Detection/D3D12Detector.swift`, not in the table. Acting on a detection
  is `D3D12Routing` (`Detection/D3D12Routing.swift`), a step after the table, not part of `Quirks`; its outcome, not a
  Bool, is what `RunSuggestionPolicy` takes as an `OtherCause`.
- A D3D12 title needs `GLUON_D3D11=d3dmetal` because DXMT's and D3DMetal's `dxgi.dll` cannot share a process
  ([diagnoses.md](references/diagnoses.md), "D3D12 on The Witcher 3 and Hogwarts Legacy").

## Adding a variable or a setting

- Variable: a constant in `GluonKit/Support/EnvKey.swift` (variables only the app reads go in
  `GluonCore/System/AppEnvKey.swift`), its line in `Launch/Usage.swift`, its row in CONFIGURATION.md. Defaults are
  written only when the key is unset.
- Backend names come from `Backend` in `Environment/GraphicsBackends.swift`; fallbacks are decided in
  `BackendSelection`, routing in `DllRouting`. A new fallback prints a notice and gets a `BackendSelectionTests` case.
- In-game setting: a field in `GluonKit/Environment/GluonSettings.swift` (shared by the app and the launcher; its
  translation to variables is `applyDefaults`), the toggle with `L()` strings, tests in both packages, and
  the row in CONFIGURATION.md ("Settings in Gluon.app").

## Prefix changes

`Prefix/` code runs on every launch: keep it idempotent, never delete user data (conflicts go to the backup folder,
ADR 0014), and keep `steamuser` a link to Wine's own profile; [diagnoses.md](references/diagnoses.md) ("The Witcher 3
start-up crash") shows what breaks otherwise. Cover each change in `PrefixSetupTests` or `ProfileLayoutTests`.
