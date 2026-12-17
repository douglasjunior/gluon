---
name: build-and-deps
description: How to change Gluon's build scripts, dependencies, cached build steps, the prebuilt runtime inputs, staging and packaging without breaking pinning or redistribution rules. Use when editing scripts/ or a component Makefile, adding or bumping a dependency, adding an input to a cached step or the runtime, shipping a new file, or touching CI workflows.
---

# Build and dependencies

Owning docs: [docs/BUILDING.md](../../../docs/BUILDING.md) (commands, native Makefiles, prebuilt runtime, packaging),
[docs/RELEASING.md](../../../docs/RELEASING.md), [docs/LICENSES.md](../../../docs/LICENSES.md) and `sbom.cdx.json`
(what ships and under which license), CONTRIBUTING.md ("Conventions", "Writing code"), ADRs 0020, 0021, 0032, 0033,
0035 and 0052.

## Adding or bumping a dependency

1. Git dependency: a submodule under `third_party/`. Archive: a component in `sbom.cdx.json`. Read pins only through
   `scripts/deps.sh`; never copy a URL, version or hash into a script, workflow or Swift file.
2. Add its license row to `docs/LICENSES.md`.
3. A Dependabot submodule bump needs `scripts/deps.sh sync` and a commit of `sbom.cdx.json`; `scripts/deps.sh check`
   must pass.
4. If a runtime uses it, check that `scripts/runtime-hash.sh --variant <variant> --list` covers it (the inputs are defined there
   only).

## Changing a cached or runtime step

- A cached step records every input in its stamp, by content and relative path, in the same change that adds the input
  (CONTRIBUTING.md, "Cached build steps record their inputs"). Examples to follow: `build_dobby` in
  `scripts/build-steam.sh` and `wine_stamp` in `scripts/build.sh`. A component built by `make` tracks its
  inputs with `-MMD` dependency files instead (`components/lsteamclient/Makefile`).
- A cached step that other worktrees may copy (`reuse_from_worktree`) follows BUILDING.md, "Worktrees and the compiler
  cache".
- Native components build through their own `Makefile`, which includes `components/native.mk` for the deployment
  target, warnings and `clang-tidy`. Put a shared flag there, not in each Makefile; a script reads a value with
  `make -s print-<VAR>`.
- A new file or directory that changes the runtime must be an input of `scripts/runtime-hash.sh` for the variants it belongs to; bump
  `RUNTIME_FORMAT` only when a rebuild is needed and no input changed, or a runtime needs a newer app, and
  `RuntimeMarker.format` with it: installed apps then keep their runtimes until users update Gluon (BUILDING.md,
  "Published runtimes").
- New script: same shape as its neighbours (header comment with `Usage:`, `set -euo pipefail`, `usage()` printed with
  `comment_block`, one function per step, `main "$@"`), helpers from `scripts/lib/common.sh`.
- A library built from a pinned archive into a prefix goes in the `LIBS` list of `scripts/build-wine-libs.sh` or
  `scripts/build-gstreamer.sh` with a `build_<name>` function; the fetch, log, stamp and rebuild steps are in
  `scripts/lib/build-prefix.sh` (its header lists the contract), a runtime hash input like the scripts.
- Build scripts never install host packages; they stop and print what is missing (`scripts/check-build-tools.sh` for
  the pinned MinGW). Ask the user before installing anything (AGENTS.md).

## Redistribution pitfalls

- D3DMetal / GPTK is never committed, staged, packed or shipped (ADR 0032). `stage-runtime.sh`,
  `runtime-artifact.sh pack` and `package-app.sh` audit for it; never weaken those audits to make a build pass.
- No CrossOver or Steam files and no built `.dylib`/`.dll`/`.exe`/`.so`/`.a` in git; the `tracked-files` check in
  `scripts/lint.sh` catches only paths naming `d3dmetal` or `crossover` and those extensions.
- Valve's `lsteamclient` source is fetched and patched at build time (ADR 0026); never commit an extracted tree.
- Names users see follow CONTRIBUTING.md ("Naming"); `lint.sh` checks only the tool display names in `manifests/`.

## Checks

- `./scripts/lint.sh` (it also runs `bash -n` and `shellcheck` on `scripts/`), `./scripts/build.sh --variant=<variant>` and
  `./scripts/smoke.sh --variant=<variant>` when a runtime changed, `./scripts/build-tool.sh` when the tool did. The linters are only the pinned ones from
  `scripts/fetch-lint-tools.sh`; never fall back to a Homebrew copy.
- A dylib's exports are checked by `dylib-exports` in `lint.sh` against the export flags in the component Makefile;
  change both together.
