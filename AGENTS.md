# Gluon — agent instructions

Gluon runs single-player Windows games from the macOS Steam client on Apple Silicon. It appears as "Gluon" in Steam's
compatibility tools and ships as `Gluon.app` in a DMG. It builds on Wine (CodeWeavers' LGPL source), Proton's
`lsteamclient`, DXMT, DXVK and vkd3d-proton, with its own launcher, setup app and Steam integration. D3DMetal is never
redistributed; users import Apple's Game Porting Toolkit themselves.

Before changing anything, read [docs/STATUS.md](docs/STATUS.md) (current state, known issues, user actions),
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), and the ADRs in [docs/adr](docs/adr/README.md) that cover the area.
[CONTRIBUTING.md](CONTRIBUTING.md) has the conventions, how to write code here and the pull request checklist; they
apply to agents exactly as to people.

## Commands

- `./scripts/build-tool.sh`: the Steam tool into `dist/tool/`. `./scripts/build.sh --variant=cx|arm64`: one Wine
  runtime into `dist/runtimes/<variant>/` (logs in `build/logs/`).
- `./scripts/install-steam.sh`: registers the built tool and runtimes in Steam; `gluon-setup uninstall` takes them out.
- `./scripts/lint.sh`, `make test` in `components/enabler`, `components/overlay-shim` and `components/steam-shim`, and
  `swift test` in `components/launcher` and `components/app`: the checks CI runs.
- `./scripts/smoke.sh --variant=cx|arm64`: the runtime checks on a built `dist/runtimes/<variant>`.
- `./scripts/package-app.sh --version X.Y.Z`: the DMG ([docs/RELEASING.md](docs/RELEASING.md)).

## Skills

`.agents/skills/` (also at `.claude/skills`) holds task guides. Each names the docs that own its facts, or
keeps them in its `references/` when only agents need them; `docs/` is for people.

- `agent-workflow`: planning, fixing, committing, reviewing or reporting a change.
- `app-ui`: any screen, dialog, text, button or layout of Gluon.app.
- `build-and-deps`: build scripts, Makefiles, dependencies, cached steps, runtime inputs, packaging.
- `code-comments`: writing or reviewing comments, doc comments and script headers.
- `docs-writing`: editing any doc, ADR or STATUS.md, and finding which doc owns a fact.
- `game-testing`: testing or benchmarking games through Steam, installing them, clicking in Steam and games, audio.
- `game-compatibility`: debugging a game, adding a quirk, a launcher variable or an in-game setting.
- `lsteamclient-patches`: adding or rebasing an lsteamclient patch, a missing Steamworks interface.
- `native-components`: any C or Objective-C under `components/`.
- `overlay-shim`: overlay hooks, or an overlay that is missing, blank, slow or leaves input stuck.
- `setup-flows`: SteamSetup, SetupFlow, the setup CLI, Restore Steam and Uninstall.
- `skill-authoring`: creating, editing or reviewing a skill.
- `steam-enabler`: enabler code, anchor files, a Steam update that broke a feature.
- `steam-validation`: collecting evidence inside the real Steam client.
- `swift-layering`: where Swift code goes, owning types, strings and Swift tests.
- `tests-best-practices`: what a change must test and how.

## Rules for agents

- **Ask the user before installing or uninstalling anything on the host, using `sudo`, or touching anything outside this
  repository, including `Steam.app`.** Record pending requests in `docs/STATUS.md` under "User actions" and go on with
  the rest.
- Test games only through Steam, never by running the launcher or Wine directly, and leave Steam as you found it
  ([validation procedure](.agents/skills/steam-validation/references/validation.md#validating-through-steam)). Do not attach debuggers to Steam or
  games.
- When testing games, open one pull request per game, holding every fix that game needed. A fix found on one game
  that also fixes others still goes in the pull request of the game where it was found, and that PR lists the other
  games it covers.
- Keep the Steam overlay on while testing a game; it breaks some games, and those breaks are bugs to fix.
- Measure before you fix. Change one variable at a time, and when the numbers you need are inside Wine or a game,
  instrument a throwaway build in your own worktree, outside the runtime and never committed.
- When a problem resists diagnosis for long, look for how Proton, upstream Wine and the projects Gluon builds on solved
  it (Proton's source is in `build/dl`; Wine bugzilla, ProtonDB and the projects' issue trackers) and follow the same
  strategy, adapted to macOS. Say in the PR or ADR which project the approach comes from.
- Refer to other projects, CodeWeavers and CrossOver above all, only with neutral facts: the code Gluon uses and its
  license. Make no comparisons or claims about commercial products, and do not copy their forum posts or tips into the
  repository.
- Never merge pull requests or push to `main`.
- Report only what you verified; list what was not validated.
- Keep `docs/STATUS.md` current when the state of the project changes. A changed decision needs a new ADR; never rewrite
  an accepted one.
