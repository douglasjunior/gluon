---
name: swift-layering
description: Where Swift code goes in Gluon's two packages and which type owns each shared fact - GluonKit layers, GluonCore Domain/System/Steam/GPTK/CLI, the Gluon SwiftUI app, single owners such as EnvKey, AppEnvKey, Paths, GptkLocation and SteamProcess, localization, SwiftLint and XCTest layout. Use when adding, moving, splitting or reviewing Swift files, app strings or Swift tests in components/launcher or components/app, or fixing a swiftlint failure.
---

# Swift layering

Owning docs: [ARCHITECTURE.md](../../../docs/ARCHITECTURE.md) ("Source layout"), CONTRIBUTING.md ("Keep logic apart
from effects", "One place per fact", "Localization"), ADRs 0022 and 0024. Lint limits are in `.swiftlint.yml`.

## Where code goes

- Logic lives in the library targets (`GluonKit`, `GluonCore`); executables (`GluonLauncher`,
  `GluonSetupCLI`) only wire it up, so tests reach the logic.
- `GluonKit` never imports the app; `GluonCore` reuses GluonKit (`SteamCompatMap`, `FileSystem`, `GptkLocation`,
  `SteamProcess`) instead of copying it. `Gluon` (UI) depends on `GluonCore` and, for shared types such as `GluonSettings`, `GluonKit`.
- GluonKit: `Support/` is the bottom layer; only `Launch/` uses `Launcher`, `Verb`, `WineCommand`, `DryRunReport`;
  other layers take a `Context`. Filesystem changes go through `Ops` so dry-run reports them.
- GluonCore: `Domain/` holds values and pure rules only (no `FileManager`, `ProcessInfo`, file reads or writes, `L()`);
  reading files for a Domain function happens in `Steam/` or `System/`, and Domain gets the text or hashes. `CLI/` is
  the top layer.
- App: Steam goes through `SteamSetup`/`SteamControl`; views never run processes or edit files. A screen's behavior
  goes in its `Model/AppModel+<Area>.swift`; Domain wording goes in `Model/<Type>+Presentation.swift`.
- One type per file, named after it; extensions as `<Type>+<Aspect>.swift`. Split a file that nears the lint limits
  along a seam, as `SteamSetup` is split.
- Only what the app or an executable uses is `public` in GluonKit.

## Single owners (search before adding)

| Fact | Owner |
|---|---|
| Environment variable names | `GluonKit/Support/EnvKey.swift`; app-only ones in `GluonCore/System/AppEnvKey.swift` |
| Backend names | `Backend` in `GluonKit/Environment/GraphicsBackends.swift` |
| App file locations | `GluonCore/System/Paths.swift` (tests pass `Paths(home:)`); launcher: `Context` |
| Where GPTK is and where it is imported | `GluonKit/Launch/GptkLocation.swift` |
| A game's prefix folders (active, parked, staged) and their `drive_c` | `GluonKit/Prefix/PrefixSlots.swift` |
| Valve's legacycompat files: folder, file list, placement in a Steam library, the record | `GluonKit/Steam/LegacyCompat.swift` |
| The Steam library that holds the game being launched (game drive, `Steam.dll`) | `GluonKit/Steam/GameLibrary.swift` |
| The prefix's Steam folder, Valve's steamclient DLLs in it, and which DLLs `ActiveProcess` names | `GluonKit/Prefix/PrefixSetup.swift` (`steamFolder`, `placeSteamClients`), `ActiveProcessDlls.swift` |
| Per-game env defaults and exe replacement | `GluonKit/Environment/Quirks.swift` (`Quirks.table`) |
| Automatic D3D12 routing and its outcome | `GluonKit/Detection/D3D12Routing.swift` (never in `Quirks`) |
| A game's `games/<appid>.json`: reading, writing, detection refresh | `GluonKit/Environment/GameState.swift` and `GameState+Files.swift` (`GameStateStore` only lists and answers) |
| SHA-256 | `GluonKit/Support/Hashing.swift` |
| The runtime format the app and launcher run (shell side: `RUNTIME_FORMAT`) | `GluonKit/Runtime/RuntimeMarker.swift` (`format`) |
| The runtime catalog's public key, URL and trust rules | `GluonCore/Domain/CatalogPublicKey.swift`, `System/RuntimeCatalogLoader.swift`, `Domain/SignedCatalog.swift` |
| Is Steam running | `GluonKit/Steam/SteamProcess.swift` |
| `config.vdf` editing | `GluonKit/Steam/SteamCompatMap.swift` |
| File checks on `URL` | `GluonCore/System/URL+FileChecks.swift` (over GluonKit's `FileSystem`) |
| Tool output decoding | `ProcessRunner` |

The app handles paths as `URL`, the launcher as `String` (CONTRIBUTING.md).

## Strings

App text uses `L("English text")` with the same English key and its translation in
`components/app/Resources/pt-BR.lproj/Localizable.strings` (CONTRIBUTING.md, "Localization"). Log lines, CLI output and
`SetupError` messages are English and not localized.

## Tests and checks

- XCTest. Launcher tests mirror the source layers in `components/launcher/Tests/GluonKitTests/<Layer>/` with helpers in
  `Support/TestSupport.swift`; app tests in `components/app/Tests/GluonCoreTests/` (`Domain/`, `System/`,
  `SetupTests.swift` with `makeEnv()`). Name the class `<Type>Tests` and the methods after the behavior.
- Tests use temp directories and injected closures; none touch the real home, `Steam.app` or Wine.
- `swift test` in both packages, and `./scripts/lint.sh` (`swiftlint --strict`, so warnings fail). Fix a finding in the
  code; a `swiftlint:disable:next` needs its reason next to it (as in `ProcessRunner.swift`).
