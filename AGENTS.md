# Gluon — agent instructions

**Read `docs/STATUS.md` (current state, known issues, backlog, user actions) and skim `docs/adr/` (why decisions were taken)
before doing anything else.** Contributor rules, design rules, and pre-commit review checklist: [CONTRIBUTING.md](CONTRIBUTING.md).

## Summary
Gluon is an open-source compatibility tool, equivalent to Valve's Proton, that runs single-player Windows games on
Apple Silicon Macs. It is selectable as "Gluon" in the native macOS Steam client and ships as `Gluon.app` in a DMG. It
reuses Wine (CodeWeavers' LGPL source, `winemac.drv`) and Proton's `lsteamclient` and launcher design, ships its own
`lsteamclient` patches, overlay shim and enabler, and ships DXMT, DXVK and vkd3d-proton. D3DMetal is never
redistributed; users import it (setup app, or `scripts/import-gptk.sh`).

## Commands
- `./scripts/build.sh` — builds everything into `dist/gluon/` (including the Swift launcher from `components/launcher`; there is no Python anywhere in Gluon's own tooling).
- `./scripts/smoke.sh` — runs all tests, prints PASS/FAIL/SKIP per item.
- `./scripts/import-gptk.sh <path>` — imports the user's own GPTK.
- `./scripts/package-app.sh --version X.Y.Z` — builds the DMG (ad hoc by default; `GLUON_SIGN_IDENTITY`/`--sign` and `APPLE_*` sign and notarize it, see [docs/RELEASING.md](docs/RELEASING.md)).
- Logs of long builds go to `build/logs/`. See [docs/BUILDING.md](docs/BUILDING.md).

## Conventions
- Everything (docs, code comments, commit messages, script output) is in English. Exception: README.pt-BR.md (user-facing Portuguese translation of README.md) and the app's pt-BR localization. Keep README.pt-BR.md in sync when README.md changes.
- Pin every dependency: git dependencies as submodules under `third_party/`, archives in `sbom.cdx.json` (read only
  through `scripts/deps.sh`).
- On feature branches, make one focused commit per milestone or significant sub-deliverable; `main` accepts squash
  merges only (one landed squash commit per PR).
- Use **Conventional Commits** in English (`type(scope): imperative summary`, e.g., `feat(wine): ...`,
  `fix(dxmt): ...`, `docs(status): ...`, `build: ...`, `test(smoke): ...`). Allowed types: `feat`, `fix`, `docs`,
  `build`, `test`, `refactor`, `chore`, `ci`. Keep subject line <= 72 chars, starting with a lowercase letter or
  digit, no trailing period.
- Never commit proprietary software or tracked binary artifacts (`git ls-files` must contain no `d3dmetal` or
  `crossover` paths and no `.dylib`, `.dll`, `.exe`, `.dmg`, `.so`, or `.a` files; enforced by `scripts/lint.sh`).
- Artifact naming: do not use "Proton", "Steam", "Mac" or "Apple" in shipped artifact names — specifically bundle/app/
  runtime file names (`Gluon.app`, `libgluon_*.dylib`, etc.), release DMG/tarball assets, and `manifests/*.vdf`
  filenames and `display_name` values (enforced by `scripts/lint.sh`). **One documented exception:** the hidden
  internal compat-tool ids `gluon_proton` and `gluon_proton_wine11` (the `compatibilitytools.d` link names and the keys
  in `manifests/*.vdf`); see [ADR 0013](docs/adr/0013-internal-tool-id-gluon-proton.md). Internal source files, helper
  scripts, and status filenames (e.g. `components/steam-shim`, `scripts/install-steam.sh`, `SteamSetup.swift`,
  `steam-status.jsonl`) are not shipped artifact names. Visible display names stay "Gluon" / "Gluon (Wine 11)".
- **ASK THE USER before installing/uninstalling anything on the host (Homebrew, etc.) or touching anything outside this repo (including Steam.app).** Never use sudo without asking. Record pending requests in `docs/STATUS.md` under "User actions" and continue with the rest. If an experimental backend does not work, document the diagnosis instead of retrying indefinitely.
- Update `docs/STATUS.md` after every significant change and before stopping, then commit.

## Architecture Decision Records
`docs/adr/` records why each significant decision was taken. Read the relevant ADRs before changing a core choice. Any change to
a significant decision needs a new ADR (copy `docs/adr/template.md`, next number, add it to `docs/adr/README.md`) and the old one
marked `Superseded by NNNN`. Never rewrite an accepted ADR; only its status and links may change.
