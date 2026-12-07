# 0029 — Steam integration hardening and guardrails

- Status: Superseded by [0035](0035-steam-build-data-and-repository-checks.md)
- Date: 2026-12-07

## Context and Problem Statement

A design review of Gluon's own Steam integration (`feat/own-steam-integration` after phase 4) identified structural
coupling, duplicated helpers, per-build constants hard-coded in C features instead of the anchor database, a racy
one-shot Metal 3 late-hook trigger, a file-size rebuild heuristic for `lsteamclient.so`, and mixed Domain/IO/localization
concerns in `GluonCore`.

## Considered Options

- **Option 1: Point-fix each finding locally.** Patch individual bugs without changing module boundaries or adding
  automated checks.
- **Option 2: Root-cause refactor with enforced guardrails.** Move all per-build Steam data into anchor schema v2,
  isolate locators and state machines into pure testable modules, extract one shared helper per pattern, replace
  size heuristics with input stamps, separate Swift Domain from IO/presentation, and enforce the rules in
  `scripts/lint.sh` and CI.

## Decision Outcome

Chosen option: "Option 2: Root-cause refactor with enforced guardrails".

1. **Anchor DB schema v2 and isolated locator (`components/enabler`):**
   - `components/enabler/anchors/<build>.json` (schema v2) holds all per-build Steam offsets, strides, message IDs,
     scan windows, instruction immediates, and timeouts. `anchor_db_init_defaults` is removed; unvalidated builds
     refuse `steamclient.dylib` hooks while POSIX/UI-anchor features (`spawn_filter`, `webpatch`) still degrade cleanly.
   - All Mach-O/ARM64 decoding lives in `locator/steamclient_locate.{h,c}`, populating one `SteamclientCtx` passed to
     features (`feat_*.c`), eliminating cross-feature globals and hex struct offsets in features.
2. **Explicit Metal 3 trigger state machine & shared overlay-shim helpers (`components/overlay-shim`):**
   - `metal3_trigger_state.{h,c}` models `IDLE -> IN_PROGRESS -> TRIGGERED | SKIPPED_*` in pure C; `metal3_trigger.m`
     caches the command-buffer `Class` probe and invokes `-[NSApplication init]` outside `os_unfair_lock`.
   - Pointer rings (`ptr_ring.h`), class hook tables (`class_hook_table.h`), ObjC hooking (`objc_hook.{h,m}`), and
     centralized capacity limits with overflow logging (`overlay_limits.h`) eliminate duplicated code; one dyld
     add-image callback in `overlay_shim.m` dispatches in documented order.
3. **Shared status writer, split patches, and build stamps:**
   - `components/shared/gluon_status_jsonl.h` is shared by `enabler` and `components/lsteamclient-compat/status_report.c`.
   - `lsteamclient` patch `0004` is split into loader (`0004`) and callback forwarding (`0005`, cached `dlsym`).
   - `scripts/build-steam.sh` uses SHA-256 input+output stamps for `lsteamclient.so` and `libdobby.a`, hides symbols
     on all three dylibs, and shares `ENABLER_PURE_SOURCES` / `GLUON_RUNTIME_COMPONENTS` with `smoke.sh` and
     `runtime-hash.sh`/`runtime-artifact.sh`.
4. **Swift Domain purity & derived validated build (`components/app`):**
   - `GluonCore/Domain/` holds pure value types and logic only (`Codable` `AnchorManifest`, `AnchorSyncPlanner`,
     `EnablerFeature`, `Decodable` `SteamCompatibilityStatus`, data-only `SteamCompatibilityNotice`).
   - File IO lives in `Steam/AnchorSync.swift` and `Steam/SteamStatusReader.swift` (read off-main in `AppModel+Home`);
     localized strings are resolved in `Model/SteamCompatibilityNotice+Presentation.swift`; validated build is derived
     from shipped `*.json` anchors with `SteamCompatibility.fallbackValidatedSteamBuild` as fallback.
5. **Enforced guardrails:**
   - `scripts/lint.sh` (run in `scripts/smoke.sh` and `--strict` in `.github/workflows/ci.yml`), `.clang-tidy`,
     `.swiftlint.yml`, and `CONTRIBUTING.md` "Design rules" / "Review checklist" prevent regressions.

### Consequences

- Good: Steam client updates that change offsets or layouts only require a new `<build>.json` anchor file, and all
  pure C/Swift decision logic is unit-tested without Steam or Dobby.
- Good: CI enforces symbol visibility, function sizes, commit conventions, and repo-level invariants automatically.
- Bad: `components/enabler/anchors/<build>.json` carries a larger schema (v2) that must be populated for new builds.
