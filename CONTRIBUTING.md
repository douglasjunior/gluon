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
- **Docs line wrap:** wrap Markdown prose at 120 columns (code blocks, tables and long links excepted).
- **Conventional Commits:** `type(scope): imperative summary`, for example `feat(wine): ...`, `fix(dxmt): ...`.
  Allowed types: `feat`, `fix`, `docs`, `build`, `test`, `refactor`, `chore`, `ci`. Subject at most 72 characters,
  starting with a lowercase letter or digit, no trailing period. Pull requests are squash-merged with the PR title as
  the commit subject (GitHub appends ` (#N)`), so the PR title follows the same rule with room for that suffix.
- **Pin every dependency**: git dependencies as submodules, archives in `sbom.cdx.json` (URL, version, SHA-256,
  license); read pins only through `scripts/deps.sh`.
- **Dependabot submodule bumps:** the PR only moves the gitlink. Run `scripts/deps.sh sync` and commit `sbom.cdx.json`
  (CI's `scripts/deps.sh check` fails otherwise). Changing runtime inputs makes `runtime.yml` publish a new prebuilt
  runtime after the merge ([docs/BUILDING.md](docs/BUILDING.md#prebuilt-runtime)).
- **Never commit proprietary software or binaries** (no D3DMetal, CrossOver or Steam files; no built `.dylib`, `.dll`,
  `.exe`, `.dmg`, `.so` or `.a`).
- **Naming:** names users see (the app, the compatibility tool display names, release assets) do not use "Proton",
  "Steam", "Mac" or "Apple". The hidden tool ids `gluon_proton` and `gluon_proton_wine11` are the one exception
  ([ADR 0013](docs/adr/0013-internal-tool-id-gluon-proton.md)); internal file names may say what they work with.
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

CI (`.github/workflows/ci.yml`) runs the same checks:

- [ ] `./scripts/lint.sh` (commit subjects, tracked files, shell, `clang-tidy`, `swiftlint`, localization, dylib
  exports).
- [ ] Native tests: `make -C components/enabler test` and `make -C components/overlay-shim test`.
- [ ] Swift tests: `swift test` in `components/launcher` and in `components/app`.
- [ ] If you touched the runtime: `./scripts/build.sh` and `./scripts/smoke.sh`; if you touched Steam integration or
  rendering, a game run through Steam (see [docs/STEAM-INTEGRATION-SPEC.md](docs/STEAM-INTEGRATION-SPEC.md#validating-through-steam)).
- [ ] An ADR if this changes a decision; docs updated (README for users, `docs/` for the rest).
- [ ] New dependencies pinned, with their license in [docs/LICENSES.md](docs/LICENSES.md).

## Writing code

- **Fix the cause.** A fix that needs a new flag, global, special case or magic number to cover an ordering, layout or
  ownership problem means the owning unit needs a redesign. Every `fix:` commit explains the cause and adds a test
  that fails without it, or says why one is impossible.
- **Keep logic apart from effects.** Decisions are pure functions with unit tests; file, process and Steam access stay
  at the edges (in Swift, `Domain/` holds no I/O and no localized text).
- **Steam build data lives in the anchor files** (`components/enabler/anchors/`), never in C code
  ([ADR 0035](docs/adr/0035-steam-build-data-and-repository-checks.md)).
- **One place per fact.** A rule, list, path or constant is defined once and used from there.

## License

By contributing you agree that your contributions are licensed under GPL-3.0-or-later (see [LICENSE](LICENSE)).
