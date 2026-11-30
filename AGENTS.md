# Gluon — agent instructions

**Read `docs/PROGRESS.md` before doing anything else.** Full project brief: [BRIEF.md](BRIEF.md).
Standing user rules: [GOAL.md](GOAL.md).

## Summary
Gluon is an open-source compatibility tool, equivalent to Valve's Proton, that runs single-player
Windows games on Apple Silicon Macs. It is selectable as "Gluon" in the native macOS Steam client.
It reuses Wine (winemac.drv), Proton's launcher/lsteamclient ideas and
NotProton's enabler, and ships DXMT, DXVK, vkd3d-proton and KosmicKrisp. D3DMetal is never redistributed;
users import it with `scripts/import-gptk.sh`.

## Commands
- `./scripts/build.sh` — builds everything into `dist/gluon/` (including the Swift launcher from `components/launcher`; there is no Python anywhere in Gluon's own tooling).
- `./scripts/smoke.sh` — runs all tests, prints PASS/FAIL/SKIP per item.
- `./scripts/import-gptk.sh <path>` — imports the user's own GPTK.
- Logs of long builds go to `build/logs/`.

## Conventions
- Everything (docs, code comments, commit messages, script output) is in English. Exception: README.pt-BR.md (user-facing Portuguese translation of README.md) and the app's pt-BR localization. Keep README.pt-BR.md in sync when README.md changes.
- Pin every dependency: git dependencies as submodules under `third_party/`, archives in `sbom.cdx.json` (read only through `scripts/deps.sh`).
- One commit per milestone or significant sub-deliverable.
- Use **Conventional Commits** in English (`type(scope): imperative summary`, e.g., `feat(wine): ...`, `fix(dxmt): ...`, `docs(status): ...`, `build: ...`, `test(smoke): ...`). Allowed types: `feat`, `fix`, `docs`, `build`, `test`, `refactor`, `chore`, `ci`. Keep subject line ≤ 72 chars, lowercase, no trailing period.
- Never commit proprietary binaries (D3DMetal, CrossOver, Steam). `git ls-files | grep -Ei 'd3dmetal|crossover'` must be empty.
- Do not use "Proton", "Steam", "Mac" or "Apple" in artifact names. **One documented exception:** the hidden internal compat-tool ids `gluon_proton` and `gluon_proton_wine11` (the `compatibilitytools.d` link names and the keys in `manifests/*.vdf`) contain "proton", because Steam's macOS client only maps Cloud path roots (WinMyDocuments, WinAppDataLocal, ...) into the compat prefix for tools whose name contains it (see NotProton `dylib/feats/compat.c`). Visible display names stay "Gluon" / "Gluon (Wine 11)".
- **ASK THE USER before installing/uninstalling anything on the host (Homebrew, etc.) or touching anything outside this repo (including Steam.app).** Record pending requests in `docs/STATUS.md` under "User actions".
- Update `docs/PROGRESS.md` after every milestone and before stopping, then commit.
