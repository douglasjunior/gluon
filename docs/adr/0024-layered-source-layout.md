# 0024 — Layered source layout for the Swift packages and the Bash scripts

- Status: Accepted
- Date: 2026-12-05

## Context and Problem Statement

The Swift launcher, the setup app and the build scripts grew feature by feature. A few files held several
responsibilities (the app's 686-line `Screens.swift` and 431-line `AppModel.swift`, a launcher `EnvBuilder` that both decided
and applied the environment), backend and environment-variable names were repeated as literals, and every script had its own
copy of root resolution, logging and argument parsing. That made changes harder to review and the decision logic harder to
test without a real Wine, Steam or filesystem.

## Considered Options

- Keep the flat layout and fix issues as they come up.
- Organize each target into layer folders, separate pure decisions from side effects, and share script boilerplate in a
  small library, with no behavior change.
- Split the code into more SwiftPM targets/modules, one per layer.

## Decision Outcome

Chosen option: layer folders inside the existing targets, plus a shared script library. It gives the separation without
changing products, executables, the public API the app uses from `GluonKit`, or any CLI, environment variable or file path.
More SwiftPM modules would force much of the internal API to become `public` and add build complexity for no user-visible
gain.

- `components/launcher/Sources/GluonKit`: `Launch/` (verbs, orchestration, the `wine` command line, dry-run report),
  `Environment/` (environment pipeline, backend selection, DLL routing, tuning, settings, quirks), `Prefix/`, `Steam/`,
  `Detection/` (D3D12), `Support/` (filesystem, process spawning, environment keys and other low-level helpers). Decisions
  (`BackendSelection.resolve`, `DllRouting.make`, `Tuning`, quirk rules, `SteamRegistry.Value`, `WineCommand`) are pure
  and unit-tested; side effects stay in `Ops`, `FS` and `Spawn`. Only the symbols the app and the executables use are public.
- `components/app/Sources/GluonCore`: `Domain/` (state, models, VDF, the setup job plan), `System/` (processes, paths,
  logging, Rosetta, system checks), `Steam/`, `GPTK/`, `CLI/`.
- `components/app/Sources/Gluon`: `App/` (entry point, launch arguments, snapshots), `Model/` (the view model as state
  plus one extension per screen area; Steam control injected through `SteamControlling`), `Views/Screens/` (one file per
  screen), `Views/Components/`, `Theme/`.
- `scripts/lib/common.sh`: repo root, `log`/`warn`/`die`, `require_tool`, `run_logged` and small utilities. Every script
  has the same shape: header, `set -euo pipefail`, constants, `usage()`, one function per step, `main "$@"`; Bash 3.2
  compatible. Scripts copied into the staged runtime (`gluon-setup.sh`, `install-steam.sh`, `import-gptk.sh`) stay
  self-contained because `scripts/lib` does not ship.

### Consequences

- Good: decision logic is covered by unit tests (launcher 27 to 57 tests, app 38 to 52); each file has one reason to change;
  scripts no longer duplicate boilerplate.
- Good: no behavior change, checked by identical launcher dry-run output, identical app snapshots and CLI output, identical
  script `--help` and error output, and a passing `smoke.sh`.
- Bad: `scripts/lib/common.sh` is a runtime-hash input, because the build scripts source it. The refactor republishes the
  prebuilt runtime once, and any later change to that file rebuilds it again, even a change that only matters to the
  packaging scripts ([0021](0021-content-addressed-prebuilt-runtime.md)). Splitting the library to avoid that was judged
  not worth the extra file while it changes rarely.
- Bad: file history needs `git log --follow` across the moves.

## More Information

Builds on [0019](0019-swift-only-launcher.md) and [0022](0022-setup-steps-native-in-swift.md); replaces neither.
