# Contributing to Gluon

Thanks for helping! Bug reports, compatibility reports and pull requests are all welcome.

## Reporting bugs and games

Open a GitHub issue. For a **game report** (works, partly works, does not start) include:

1. The game, its Steam app id and the graphics API it uses (DirectX 9, 11 or 12, if you know).
2. The tool variant (**Gluon** or **Gluon (Wine 11)**), your Mac model, macOS version, and whether the Game Porting Toolkit was imported.
3. What works and what does not (start-up, rendering, input, saves, overlay), and any launch options you used.
4. The log `~/Library/Application Support/gluon/last-run.log`, ideally captured with the launch option `/usr/bin/env GLUON_LOG=1 %command%` (see [docs/CONFIGURATION.md](docs/CONFIGURATION.md)). For setup problems, attach `~/Library/Logs/Gluon/setup.log`.
5. If you wrote a per-game fix, the quirk entry (see below).

The same fields are in the issue forms and in [docs/GAMES.md](docs/GAMES.md#how-to-report-a-game). Search existing issues first.

## Development setup

Build from source, run the tests and package the app: [docs/BUILDING.md](docs/BUILDING.md). How it fits together: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Read [docs/STATUS.md](docs/STATUS.md) for the current state and the [ADRs](docs/adr/README.md) before larger changes.

## Conventions

- **English everywhere:** docs, code comments, commit messages and script output.
- **Docs line wrap:** wrap Markdown prose lines at 120 columns (excluding fenced code blocks, Markdown tables, and lines
  containing URLs or Markdown links; checked on added/changed lines by `scripts/lint.sh`).
- **Conventional Commits:** `type(scope): imperative summary`, for example `feat(wine): ...`, `fix(dxmt): ...`,
  `docs(status): ...`. Allowed types: `feat`, `fix`, `docs`, `build`, `test`, `refactor`, `chore`, `ci`. Subject line at
  most 72 characters, starting with a lowercase letter or digit, no trailing period. Use one focused commit per
  milestone or sub-deliverable on branches; GitHub allows only **squash merge**, with the landed squash commit title =
  `<PR title> (#N)` and message = PR body: PR CI (`pr-title.yml`) validates the PR title with room for `" (#N)"` so the
  landed squash commit stays <= 72 characters, push-to-`main` CI (`ci.yml`) validates that single landed squash commit
  (`HEAD~1..HEAD`), and local `./scripts/lint.sh` checks unpushed commits (`@{u}..HEAD`).
- **Pin every dependency**: git dependencies as submodules, archives in `sbom.cdx.json` (URL, version, SHA-256,
  license); read pins only through `scripts/deps.sh`.
- **Dependabot submodule bumps:** the PR only moves the gitlink. Run `scripts/deps.sh sync` and commit `sbom.cdx.json`
  (CI's `scripts/deps.sh check` fails otherwise). Changing runtime inputs makes `runtime.yml` publish a new prebuilt
  runtime after the merge ([docs/BUILDING.md](docs/BUILDING.md#prebuilt-runtime)).
- **Never commit proprietary software or tracked binaries** (`git ls-files` must contain no `d3dmetal` or `crossover`
  paths and no `.dylib`, `.dll`, `.exe`, `.dmg`, `.so`, or `.a` files; CI checks it).
- **Naming:** do not use "Proton", "Steam", "Mac" or "Apple" in shipped artifact names — specifically bundle/app/runtime
  file names (`Gluon.app`, `libgluon_*.dylib`, etc.), release DMG/tarball assets, and `manifests/*.vdf` filenames and
  `display_name` values. The one documented exception is the hidden internal compat-tool ids `gluon_proton` and
  `gluon_proton_wine11` (the `compatibilitytools.d` link names and the keys in `manifests/*.vdf`); see
  [ADR 0013](docs/adr/0013-internal-tool-id-gluon-proton.md). Internal source files, helper scripts, and status
  filenames (`components/steam-shim`, `scripts/install-steam.sh`, `SteamSetup.swift`, `steam-status.jsonl`) are not
  shipped artifact names. Visible display names stay "Gluon" and "Gluon (Wine 11)".
- **Host safety (agents and scripts):** ask the user before installing or uninstalling anything on the host (Homebrew and so on) or touching anything outside the repository, including `Steam.app`. Record pending requests in `docs/STATUS.md` under "User actions". Build scripts must never install host packages.

See [AGENTS.md](AGENTS.md) for the rules AI coding agents follow, and our [Code of Conduct](CODE_OF_CONDUCT.md). Report security issues privately as described in [SECURITY.md](SECURITY.md).

## Architecture Decision Records

[docs/adr](docs/adr/README.md) explains **why** each significant decision was taken (Wine base, graphics backends, how Steam is integrated, signing, dependency pinning and so on). Read the relevant ADRs before changing a core choice.

- A change to a significant decision needs a **new ADR**: copy [docs/adr/template.md](docs/adr/template.md), use the next number, add it to the index in [docs/adr/README.md](docs/adr/README.md), and mark the old ADR `Superseded by NNNN` (if replaced) or `Amended by NNNN` (if still in force with specific parts updated).
- **Never rewrite an accepted ADR.** Only its status line and links may be edited afterwards; the original reasoning is history.
- Write ADRs from facts (measurements, commits, upstream behavior), not intentions.

## Adding a per-game quirk

Quirks are Proton-style per-app fixes keyed by Steam app id: environment defaults (an exported variable wins) and optionally `exe_replace` (run another executable instead of a broken launcher).

- The shipped implementation is Swift: `components/launcher/Sources/GluonKit/Environment/Quirks.swift` (`Quirks.table`).
- Add the entry with a one-line comment explaining why, add or adjust a test in `components/launcher/Tests/GluonKitTests`, record the game in [docs/GAMES.md](docs/GAMES.md) and the diagnosis in [docs/STATUS.md](docs/STATUS.md). How quirks and automatic DirectX 12 detection work: [ADR 0012](docs/adr/0012-per-game-quirks-and-automatic-d3d12-detection.md) and "Per-game quirks" in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
- `GLUON_NO_QUIRKS=1` turns all of it off, which is handy to verify a quirk is needed.

## Localization

The app is localized in English and Brazilian Portuguese. `components/app/Resources/pt-BR.lproj/Localizable.strings` is the hand-written source: each key is the English text and the value is the translation (`"Key" = "Valor";`). `components/app/build-app.sh` generates `en.lproj` from those keys. To add or change a string, use `L("English text")` in the Swift code (`components/app/Sources`), add the key with its pt-BR translation to `Localizable.strings` (the file must pass `plutil -lint`), and keep the English wording identical in both places. A new language is a new `<code>.lproj/Localizable.strings` folder in `components/app/Resources/`.

## Pull request checklist

CI (`.github/workflows/ci.yml`) must pass. You can run the same checks locally:

- [ ] Lint: `./scripts/lint.sh` (runs commit-subject, naming, shell, `clang-tidy`, `swiftlint`, `plutil`, dylib export allowlist, and repo-rule checks).
- [ ] Swift launcher tests: `cd components/launcher && swift test`
- [ ] App tests: `cd components/app && swift test`
- [ ] If you touched the runtime: `./scripts/smoke.sh`
- [ ] ADR added or updated if this changes a decision (see above).
- [ ] Commits and PR title follow Conventional Commits (PR title leaves room for `" (#N)"` so the squash commit on `main` is <= 72 characters); docs updated (README for user-facing changes, `docs/` for technical ones).
- [ ] No proprietary binaries; new dependencies pinned (submodule or `sbom.cdx.json`) with their license in [docs/LICENSES.md](docs/LICENSES.md).

## Design rules

- **Root-cause fixes:** do not add flags, globals, or special-case branches to paper over ordering or layout bugs; redesign the unit (e.g. explicit state machines, one resolved context passed to features).
- **Per-build Steam data in the anchor DB only:** offsets, strides, message IDs, instruction immediates, scan windows, and Steam timeouts live in `components/enabler/anchors/<build>.json`. C code holds generic decoders that verify those values.
- **Locator isolation & fixtures:** Mach-O / ARM64 decoding lives in `components/enabler/locator/` and is unit-tested against byte fixtures in `components/enabler/tests/`.
- **One helper per pattern:** share one helper for feature status/logging, all-or-nothing hook installation with
  rollback, ObjC method hooking, pointer rings, bounded file reads, C unit-test runners
  (`components/shared/gluon_test.h`), per-component `Makefile`s, and runtime component lists
  (`GLUON_RUNTIME_COMPONENTS`).
- **Build staleness stamps:** cached builds (`lsteamclient.so`, `libdobby.a`, Wine sources) must stamp their inputs and rebuild when patches, commits, or flags change; never use file-size heuristics.
- **Swift Domain purity & layer boundaries:** `GluonCore/Domain/` holds pure value types and logic only (no `L()`,
  `FileManager`, `Data(contentsOf:)`, `.write(to:)`, `ProcessInfo`, or `import GluonKit`, `Codable` models instead of
  `JSONSerialization`, at most one top-level type per file). `GluonCore/System/` must not call `Steam/`; `Gluon/Model/`
  and `Gluon/Views/` must not call `FileManager` or `ProcessInfo`. Env var string literals (`"GLUON_*"`) live only in
  `EnvKey.swift`, `AppEnvKey.swift`, and `Usage.swift`. Localized text is resolved in presentation.
- **Single source of truth for runtime inputs:** `scripts/runtime-hash.sh` `INPUT_PATHS` and
  `.github/workflows/runtime.yml` `on.push.paths` must stay in sync (enforced by `scripts/lint.sh`).

## Review checklist

Agents must check their own diff before committing:

1. `./scripts/lint.sh` passes with zero failures (including `clang-tidy` with `--header-filter` across all C/ObjC
   components, `swiftlint`, `domain-purity`, `layer-boundaries`, `no-scattered-env-keys`, `no-hex-offsets`,
   `runtime-inputs-sync`, and `docs-wrap`).
2. `./scripts/smoke.sh` (when runtime/C code changed) and `swift test` (launcher and app) pass.
3. Every design rule above holds on the diff (no duplicated helpers, no hex struct offsets in `features/`,
   `anchor_db.c`, `steamclient_locate.c`, `overlay-shim`, or `patches/lsteamclient/`, no `L()` or IO in `Domain/`).

## License

By contributing you agree that your contributions are licensed under GPL-3.0-or-later (see [LICENSE](LICENSE)).
