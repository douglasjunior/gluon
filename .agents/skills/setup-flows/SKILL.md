---
name: setup-flows
description: How to change the way Gluon.app and gluon-setup attach Gluon to Steam and take it out again - SteamSetup steps, SetupFlow install and uninstall, try-out, config.vdf mapping, anchor sync, dry-run, the Home compatibility notice and what must never be touched on the user's Mac. Use when editing components/app/Sources/GluonCore/Steam, the setup CLI, install-steam.sh or import-gptk.sh, Home, Restore Steam or Uninstall Gluon.
---

# Setup flows

Owning docs: ADR 0022 (one Swift implementation for the app, the CLI and the shell shims), ADR 0013 (tool ids),
[BUILDING.md](../../../docs/BUILDING.md) ("Register in Steam": flags and effects), the spec's "Status file" section,
CONTRIBUTING.md ("Keep logic apart from effects"). The flows are short; read `Steam/SetupFlow.swift` and
`Steam/SteamSetup*.swift` in `components/app/Sources/GluonCore` rather than a summary.

## Adding or changing a step

1. Put the step on `SteamSetup` (prompt-free, one effect) and its order, question and log lines in `SetupFlow`. Never
   implement a Steam step in a view, in `SetupCLI` or in a shell script.
2. Wrap the effect in `SetupFlow.perform`: it is the one place that decides dry-run (`[dry-run] would ...`) and asks
   for confirmation. A step that bypasses it breaks `--dry-run` and `GLUON_DRY_RUN=1`.
3. Pure planning goes in `Domain/` (as `AnchorSyncPlanner`, `SetupJobPlan`); file reading and writing stay in `Steam/`
   or `System/`; paths come from `Paths`.
4. Host effects tests must not run are injectable on `SteamSetup` (`codesign`, `steamRunning`, `openApp`,
   `hardenedRuntime`); a new one follows the same pattern.
5. Uninstall and Restore Steam must still undo everything install does; cancelling an install in the app runs the
   uninstall flow.
6. Test in `components/app/Tests/GluonCoreTests/SetupTests.swift` with `makeEnv()` (fake runtime and fake
   `Steam.app` in a temp directory), including the dry-run path; pure parts in `Tests/GluonCoreTests/Domain/`.
7. New text shown in the app uses `L()` with its pt-BR key (CONTRIBUTING.md, "Localization"); CLI and log lines stay
   English.

## Rules that protect the user's Mac

- Valve's files are fetched by `LegacyCompatFetcher` (`GluonCore/LegacyCompat`), only from the setup side, only into
  `Paths.legacyCompatDir`, verified against Valve's manifest; the launcher never touches the network
  ([0039](../../../docs/adr/0039-valve-legacycompat-files-fetched-from-valve.md)). Failure to fetch never fails an
  install. The launcher places `Steam.dll` only at a Steam library root and records it with its hash
  (`LegacyCompat.placementsFile`); uninstall removes exactly the recorded files that still match, never one Gluon did
  not write or the user changed. The steamclient DLLs go only into the prefix, Gluon's own, and need no record.
- `config.vdf` is edited only through `SteamCompatMap` (`components/launcher/Sources/GluonKit/Steam`), only while
  Steam is not running, only inside `CompatToolMapping`, with a backup in `Paths.backupsDir` first. Steam rewrites the
  file on exit, so an edit made while it runs is lost; return a skipped outcome instead of failing.
- Quit Steam with `SteamControl.quit` (quit event, then `steam://exit`); never kill it. `SteamProcess.isRunning`
  (GluonKit) is the one "is Steam running" check.
- Inside `Steam.app` only `Contents/Info.plist`, `Contents/MacOS/libgluon_enabler.dylib` and the signature change,
  only in `installEnabler` / `uninstallEnabler`. Try-out changes nothing in `Steam.app`.
- Never delete a file in `Steam.app` before its replacement is there: without App Management macOS allows the deletion
  and refuses the new file.
- Remove only what Gluon created: tool links that are symlinks, anchor files whose hash still matches the managed
  manifest. `Paths.removeUserData()` removes only `Paths.userDataNames`.
- Never retry with elevated rights or `sudo`; a permission failure becomes `SetupError.isPermissionDenied`, which the
  app explains.
- Setup knows only the current layout; there is no migration from older installs
  ([0036](../../../docs/adr/0036-no-migration-from-pre-release-installs.md)) or between versions
  ([0077](../../../docs/adr/0077-an-update-sets-up-again.md)): an update resets Gluon's records and sets up again. A
  new installed part joins `SteamSetup.needsSetupAgain` (`SteamSetup+Update.swift`), and a new file Gluon saves joins
  its `records` when an update must reset it.

## Home notice

`SteamStatusReader` reads the status file, `SteamCompatibilityStatus.parse` (Domain) folds it and
`SteamCompatibilityNotice` decides whether there is a notice; wording lives in
`Gluon/Model/SteamCompatibilityNotice+Presentation.swift`. A new feature name or status field changes
[steam-client.md](../steam-enabler/references/steam-client.md), the
enabler and `Domain/EnablerFeature.swift` together.

## Manual checks

`./scripts/install-steam.sh --dry-run` previews a change without touching Steam. Anything that really modifies
`Steam.app` or `config.vdf` on this machine needs the user (AGENTS.md); record it under "User actions" in STATUS.md.
