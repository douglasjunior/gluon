---
name: steam-enabler
description: How to change Gluon's arm64 Steam enabler (components/enabler) - core, locator and feature layers, the reference anchor file and its schema, feature status reporting, all-or-nothing hooks, and what to do when a Steam update breaks a feature. Use when editing enabler C code, an anchor JSON, a locator or a feature, when steam-status.jsonl shows a failed feature or an untested build, or when supporting a new Steam client build.
---

# Steam enabler

Owning docs: [steam-client.md](references/steam-client.md) (measured facts about the client, and its "Enabler" section: features,
anchors, status file), [anchor-maintenance.md](references/anchor-maintenance.md) (a new Steam build), ADRs 0028, 0035, 0058 and 0075,
CONFIGURATION.md (`GLUON_ENABLER_*`). Rules shared with the other native components (exports, locks, logging,
Makefile, format) apply too.

## A Steam update broke a feature

1. Read `~/Library/Application Support/gluon/steam-status.jsonl`: `"tested":false` means the running
   `steamclient.dylib` is not the reference's, and the reference is tried on it anyway; `no usable anchor file` means no
   file of the anchors folder parses; a detail about Steam crashing twice is the crash guard's (steam-client.md, "Crash loop on
   an untested build"); any other `failed` detail names the locator or hook that failed.
2. A new tested build replaces `components/enabler/anchors/<build>.json`, checked with `anchor_probe`, following
   anchor-maintenance.md step by step. No C change when only values moved; values the code shows are read from it, not
   edited.
3. If a locator cannot express the new code shape, change the generic decoder in `locator/` with a byte fixture
   (`tests/fixtures/arm64_snippets.h`) and a test first. Never special-case a build in C.
4. Validate in try-out mode through Steam and leave Steam as found
   ([validation.md](../steam-validation/references/validation.md)).

## Layers

- `core/`: configuration, process roles (`enabler_process.c`), logging, status writing, the hook installer and the
  constructor (`enabler_init.c`).
- `locator/`: the anchor file parser and every Mach-O / ARM64 decoder. Locators return `NULL` or the reason they
  failed; features never decode instructions.
- `features/`: one `feat_*.c` per feature and its pure helpers.

## Adding or changing a feature

- A feature that hooks `steamclient.dylib` is a `SteamclientFeature` (`features/steamclient_features.h`): name,
  optional `depends_on`, `not_located`, `install`. `steamclient_features_install` runs the common steps (disabled by
  `GLUON_ENABLER_DISABLE`, dependency, located) and writes its status; list it in `k_features` after its dependency.
- The other features are declared in `features/libc_features.h` and report through `core/enabler_report.h`
  (`enabler_report_if_disabled` first, then `_ok`, `_failed`, `_skipped`, `_pending`). Never format a status line in
  a feature.
- Install a feature's hooks with one `enabler_install_hooks` call (`core/enabler_hooks.h`): all or none. Never call
  `DobbyHook` from a feature.
- Report `pending` until the outcome is known; write `failed` only when it is established (steam-client.md, "Status file").
- A new pure source goes in `PURE_SRCS` of `components/enabler/Makefile` and gets cases in `tests/enabler_test.c`;
  hook code goes in `RUNTIME_SRCS`. What the constructor does, and in which order, is tested by `tests/load/`, which
  `make test` runs on the whole enabler in stand-ins for Steam's processes.
- A new or renamed feature updates steam-client.md, CONFIGURATION.md (`GLUON_ENABLER_DISABLE`) and
  `components/app/Sources/GluonCore/Domain/EnablerFeature.swift` together; a new feature needs an ADR.

## Changing the anchor schema

A value an instruction shows is read by the locator, not stored (ADR 0058). Change together: the struct in
`locator/anchor_db.h`, the field table in `locator/anchor_db.c`, the `anchors/*.json` file (its schema version
included), the tests in `tests/enabler_test.c`, `tools/anchor_probe.c` when it prints the
field, and the field table in anchor-maintenance.md. A value no instruction can confirm belongs under
`unverified_layout`; never move a value there to skip its verification.

## Pitfalls

- No Steam offset, stride, message id, immediate, scan window or build id in C or comments; only in the anchor files
  and tests.
- Never attach a debugger to Steam; measure `steamclient.dylib` statically (anchor-maintenance.md, step 4).
- `spawn_filter` must keep the enabler out of every child (games, Wine, `gluon`): check with `ps eww <pid>` after a
  change to it.
- Checks: `make -C components/enabler test`, `./scripts/lint.sh`, then try-out mode through Steam with every feature
  `ok` (or `webpatch` `pending` when Steam serves its UI from cache).
