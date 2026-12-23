---
name: tests-best-practices
description: What a Gluon change must test and how - native unit tests through component Makefiles and gluon_test.h, byte fixtures instead of Steam binaries, Swift XCTest with temp directories and injected effects, smoke.sh items, and the failing-first rule for fixes. Use when adding, changing or reviewing tests, fixtures or smoke items, or deciding what a change must cover before it is done.
---

# Tests best practices

The checks themselves are listed in AGENTS.md ("Commands") and CONTRIBUTING.md ("Pull request checklist");
BUILDING.md ("Native and Swift tests", "Test") says how they are built and run.

## What must be tested

- A `fix:` adds a test that fails without the fix, for the stated cause (CONTRIBUTING.md, "Fix the cause"). Watch it
  fail before fixing.
- Every pure decision: backend selection, routing, tuning, quirks, setup plans, status parsing, VDF and anchor parsing,
  locators, webpatch rules, overlay policy, command-line quoting. If a decision cannot be tested without hooks,
  dyld, Steam or Wine, move it into a pure file first.
- Every named limit and fallback has a case at and past the limit, and a case for each outcome (`ok`, `failed`,
  `skipped`, `pending`).
- Behavior visible only in Steam or a game is validated through Steam ([validation.md](../steam-validation/references/validation.md)) and the
  evidence goes to the pull request.

## Native tests

- Each component's `make test` builds and runs its tests in `build/<name>/` (enabler, overlay-shim, overlay-loader, steam-shim);
  `smoke.sh` and CI call the same targets. Do not write another compile-and-run loop.
- Tests use `GLUON_ASSERT` and `GLUON_RUN_TEST` from `components/shared/gluon_test.h`, one `test_*` function per
  behavior.
- Enabler tests compile the same `PURE_SRCS` as the dylib; temporary files go under `GLUON_TEST_TMP` (`build/enabler`).
- Overlay shim: pure policy in `tests/overlay_pure_test.m`, ObjC hooking against fake classes in
  `tests/overlay_objc_test.m`, loading the built dylib and resolving its entry point in `tests/overlay_rtld_test.c`.
  Never hook real `NSApplication` or Metal classes in a test.
- **Byte fixtures, not binaries.** Reduce a Steam finding to the few instruction words or lines that reproduce it
  (`components/enabler/tests/fixtures/arm64_snippets.h`, `sp_compat_snippet.js`) with a comment saying what each
  models. Never commit `steamclient.dylib`, `steamui` files, game files, D3DMetal or any built binary.
- Per-build data in a test comes from anchor JSON the test writes, unless the test is about a shipped anchor file.

## Swift tests

- Mirror the source layer (`Tests/GluonKitTests/<Layer>/<Type>Tests.swift`), name methods after the behavior.
- Each test works in its own temp directory (`makeTemp()` in `TestSupport.swift`, `SetupTests.makeEnv()`), never in
  `$HOME`, `/Applications` or the real Steam folder. Replace host effects with the injectable closures and
  `Ops(dryRun: true)`.

## Determinism

- No network, real Steam, user `~/Library`, clock or GPU dependence; inject paths, environment and time.
- No `sleep` to wait for a result; bound any wait and fail with a message.
- Sort anything that comes from a directory listing, dictionary or set before comparing; assert exact values.

## smoke.sh

A new item uses `run_check <name> <required:0|1> <skip reason or empty> <command...>`; a missing optional component
is `SKIP` with its reason, never `FAIL` and never silently absent. Keep the smoke summary in `docs/STATUS.md`
("Current state") true when an item's outcome changes.
