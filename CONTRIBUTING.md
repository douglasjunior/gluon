# Contributing to Gluon

Thanks for helping! Bug reports, compatibility reports and pull requests are all welcome.

## Reporting bugs and games

Open a GitHub issue. For a **game report** (works, partly works, does not start) include:

1. The game, its Steam app id and the graphics API it uses (DirectX 9, 11 or 12, if you know).
2. The tool variant (**Gluon** or **Gluon (Wine 11)**), your Mac model, macOS version, and whether the Game Porting Toolkit was imported.
3. What works and what does not (start-up, rendering, input, saves, overlay), and any launch options you used.
4. The log `~/Library/Application Support/gluon/last-run.log`, ideally captured with the launch option `GLUON_LOG=1 %command%` (see [docs/CONFIGURATION.md](docs/CONFIGURATION.md)). For setup problems, attach `~/Library/Logs/Gluon/setup.log`.
5. If you wrote a per-game fix, the quirk entry (see below).

The same template is in [docs/GAMES.md](docs/GAMES.md#how-to-report-a-game). Search existing issues first.

## Development setup

Build from source, run the tests and package the app: [docs/BUILDING.md](docs/BUILDING.md). How it fits together: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Read [docs/PROGRESS.md](docs/PROGRESS.md) for the current state before larger changes.

## Conventions

- **English everywhere:** docs, code comments, commit messages and script output.
- **Conventional Commits:** `type(scope): imperative summary`, for example `feat(wine): ...`, `fix(dxmt): ...`, `docs(status): ...`. Allowed types: `feat`, `fix`, `docs`, `build`, `test`, `refactor`, `chore`, `ci`. Subject line at most 72 characters, lowercase, no trailing period. One commit per milestone or significant sub-deliverable.
- **Pin every dependency**: git dependencies as submodules, archives in `sbom.cdx.json` (URL, version, SHA-256, license); read pins only through `scripts/deps.sh`.
- **Dependabot submodule bumps:** the PR only moves the gitlink. Run `scripts/deps.sh sync` and commit `sbom.cdx.json` (CI's `scripts/deps.sh check` fails otherwise). Changing runtime inputs makes `runtime.yml` publish a new prebuilt runtime after the merge ([docs/BUILD-PIPELINE.md](docs/BUILD-PIPELINE.md)).
- **Never commit proprietary binaries** (D3DMetal, CrossOver, Steam). `git ls-files | grep -Ei 'd3dmetal|crossover'` must print nothing; CI checks it.
- **Naming:** do not use "Proton", "Steam", "Mac" or "Apple" in artifact names. The one documented exception is the hidden internal compat-tool ids `gluon_proton` and `gluon_proton_wine11` (the `compatibilitytools.d` link names and the keys in `manifests/*.vdf`): Steam's macOS client only maps Cloud path roots into the prefix for tools whose name contains "proton". The names users see stay "Gluon" and "Gluon (Wine 11)".
- **Host safety (agents and scripts):** ask the user before installing or uninstalling anything on the host (Homebrew and so on) or touching anything outside the repository, including `Steam.app`. Record pending requests in `docs/STATUS.md` under "User actions". Build scripts must never install host packages.

See [AGENTS.md](AGENTS.md) for the full project rules.

## Adding a per-game quirk

Quirks are Proton-style per-app fixes keyed by Steam app id: environment defaults (an exported variable wins) and optionally `exe_replace` (run another executable instead of a broken launcher).

- The shipped implementation is Swift: `components/launcher/Sources/GluonKit/Quirks.swift` (`Quirks.table`).
- The Python reference `launcher/gluon` keeps the same table (`APP_QUIRKS`). Both must stay identical: `./tests/launcher-parity.sh` diffs them.
- Add the entry with a one-line comment explaining why, add or adjust a test in `components/launcher/Tests/GluonKitTests`, record the game in [docs/GAMES.md](docs/GAMES.md) and the diagnosis in [docs/STATUS.md](docs/STATUS.md). Details of how quirks and automatic DirectX 12 detection work: "Per-game quirks" in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
- `GLUON_NO_QUIRKS=1` turns all of it off, which is handy to verify a quirk is needed.

## Localization

The app is localized in English and Brazilian Portuguese. `components/app/Resources/pt-BR.lproj/Localizable.strings` is the hand-written source: each key is the English text and the value is the translation (`"Key" = "Valor";`). `components/app/build-app.sh` generates `en.lproj` from those keys. To add or change a string, use `L("English text")` in the Swift code (`components/app/Sources`), add the key with its pt-BR translation to `Localizable.strings` (the file must pass `plutil -lint`), and keep the English wording identical in both places. A new language is a new `<code>.lproj/Localizable.strings` folder in `components/app/Resources/`.

## Pull request checklist

CI (`.github/workflows/ci.yml`) must pass. You can run the same checks locally:

- [ ] Lint: `bash -n scripts/*.sh tests/*.sh components/app/build-app.sh gluon-cli`, `python3 -m py_compile launcher/gluon scripts/steam-compat-map.py`, `plutil -lint components/app/Resources/pt-BR.lproj/Localizable.strings`, and the `d3dmetal|crossover` check above.
- [ ] Swift launcher tests: `cd components/launcher && swift test`
- [ ] Launcher parity test (Python vs Swift): `./tests/launcher-parity.sh`
- [ ] App tests: `cd components/app && swift test`
- [ ] If you touched the runtime: `./scripts/smoke.sh`
- [ ] Commits follow Conventional Commits; docs updated (README for user-facing changes, `docs/` for technical ones).
- [ ] No proprietary binaries; new dependencies pinned (submodule or `sbom.cdx.json`) with their license in [docs/LICENSES.md](docs/LICENSES.md).

## License

By contributing you agree that your contributions are licensed under GPL-3.0-or-later (see [LICENSE](LICENSE)).
