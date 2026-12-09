# 0022 — Setup steps native in Swift (one `SteamSetup` component)

- Status: Amended by [0036](0036-no-migration-from-pre-release-installs.md)
- Date: 2026-12-01

## Context and Problem Statement

`Gluon.app` ran two bash scripts on the user's Mac, `scripts/install-steam.sh` and `scripts/import-gptk.sh`, and learned how
far they had got by parsing their `==> N.` output lines. The logic was duplicated: the compat launch mode
("Open Steam without modifying it") re-implemented parts of step 2 in Swift and forgot the `compatibilitytools.d` link and,
later, the config.vdf default. Which Steam steps ran, in which order, was spread over a script, a wrapper that parsed it,
a second launcher type and the view model. [0019](0019-swift-only-launcher.md) already moved the launcher and the config.vdf
editor to Swift; these two scripts were the last shell on the user's machine. ([0016](0016-cli-setup-wizard.md) and
[0017](0017-swiftui-setup-app-distributed-as-dmg.md) set the CLI and app delivery this builds on.)

## Considered Options

- Keep the scripts and fix each divergence by hand.
- Port to Swift in `GluonCore`, keep the app calling functions, and keep the script names as thin shims for developers.
- Port to Swift and delete the scripts, updating every reference.

## Decision Outcome

Chosen option: "Port to Swift, keep thin shims".

- **`SteamSetup`** (`GluonCore`) is the one component for attaching Gluon to Steam. Its steps are small, prompt-free and
  individually testable: `registerTool` (compatibilitytools.d link plus legacy cleanup), `registerWine11Tool`,
  `copySignatures`, `installEnabler` / `uninstallEnabler` (Info.plist backup, `LSEnvironment`, ad-hoc `codesign`),
  `applyMapping` / `clearMapping` (config.vdf), and `launchCompat` (register, signatures, optional default, start Steam with the
  enabler injected, Steam.app untouched). Side effects that need the host (`codesign`, "is Steam running", `open`) are injectable,
  so tests run against temp dirs and a fake `Steam.app` and never touch the real one.
- **`SetupFlow`** composes the steps into the old script's flows (install, `--uninstall-enabler`, `--uninstall-wine11`) with its
  questions, dry-run and log lines. The app runs it with `autoYes` and receives structured step callbacks (`InstallStep`)
  instead of parsing text. **`GptkImporter`** is the port of `import-gptk.sh`.
- config.vdf editing reuses `SteamCompatMap` from the launcher's `GluonKit` (the app package depends on it by path), rather than
  spawning the `steam-compat-map` tool or copying its code.
- One "close Steam" flow in the app (`confirmSteamClosed` then `SteamControl.quit`, the macOS quit Apple Event) serves install, restore and Open Steam; Open Steam asks first when Steam is running, because config.vdf may
  only change while Steam is closed.
- **CLI:** `gluon-setup` (`components/app`, product `GluonSetupCLI`, logic in `GluonCore/SetupCLI.swift`) takes the scripts' flags.
  `scripts/install-steam.sh` and `scripts/import-gptk.sh` stay as shims that `exec` it via `scripts/gluon-setup.sh`, which finds the
  binary next to itself (staged runtime, `dist/gluon/scripts/`) or builds it from the checkout. `install-launcher.sh` builds it into
  `dist/gluon/scripts` and the staged runtime, like the launcher. Build scripts (`build*.sh`, `stage-*.sh`, `package-app.sh`, ...) stay shell.

### Consequences

- Good: one implementation of every Steam step shared by the install flow, the compat launch and the CLI; typed errors and
  progress instead of parsing output; unit tests for every step (previously only a dry-run smoke).
- Good: no bash 3.2 or PlistBuddy quirks on the user's Mac; Info.plist is edited with `PropertyListSerialization`.
- Bad: the app and launcher packages are now coupled by a path dependency; the CLI needs a Swift build on a fresh checkout.
- Bad: small deliberate differences from the scripts: unknown flags are an error (the script ignored them); state paths honour
  `GLUON_APP_SUPPORT` / `GLUON_STEAM_SUPPORT` like the rest of the app.

## More Information

[0019](0019-swift-only-launcher.md), [0016](0016-cli-setup-wizard.md), [0017](0017-swiftui-setup-app-distributed-as-dmg.md),
[BUILDING.md](../BUILDING.md). No earlier decision is reversed.
