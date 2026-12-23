# 0065 — Steam's UI scripts are found by content, and a gate may be a call of an imported function

- Status: Proposed
- Date: 2026-12-20

## Context and Problem Statement

[0035](0035-steam-build-data-and-repository-checks.md) (item 3) decided the `webpatch` outcome by the scripts the anchor
file lists. Steam's UI is now a set of ES-module chunks named by the hash of their content (`chunk~<hash>.js`), and
Steam updates it independently of `steamclient.dylib`, so a name recorded in an anchor file is stale after any UI
update while the anchor file still matches the running client. The same update changed the gate in front of each anchor:
the platform check is no longer `(0,<mod>.<fn>)()` but a bare call of a function the chunk imports
(`import{...,Tn as gt,...}from"./chunk~<hash>.js?..."`). With neither found, `webpatch` stayed `pending` and the
Compatibility pages were missing.

## Considered Options

- Keep listing file names and update the anchor file after each UI update.
- List a name pattern in the anchor file.
- Read every `.js` file under `steamui/` and decide by its content.

## Decision Outcome

Chosen option: "Read every `.js` file under `steamui/`", because no name is stable and the text of a script is the only
thing that says whether it holds an anchor.

1. The anchor file no longer has `webpatch.files` (schema version 5). A read-only open of a `.js` file under a
   `steamui` directory is read, searched for the anchors and served unchanged when none has a gate.
2. A gate is `(0,<mod>.<fn>)()` or `<fn>()` where `<fn>` is a bare identifier (not a method call) that an
   `import{...}from` clause of the same script binds, as `name` or `name as <fn>`. The nearest gate within
   `gate_scan_back` characters before an anchor is replaced.
3. The outcome is `ok` once every anchor was patched in some script, `failed` as soon as a script holds an anchor that
   no script so far has patched and none of whose occurrences in it has a gate, and `pending` otherwise (Steam may
   serve its UI from the cache). Steam opens its scripts in any order, so an `ok` that comes later replaces a `failed`.
   No timer or directory scan decides it, as in 0035.

### Consequences

- Good: a UI update does not need a new anchor file; only a change of the gate's shape or of an anchor string does.
- Bad: every UI script is read when Steam opens it (about 490 files, 103 MB, about 40 ms in total when measured), and a
  script that holds an anchor string for another purpose without a gate, opened before the script that patches that
  anchor, reports `failed` until that script is opened.

## More Information

Amends item 3 of [0035](0035-steam-build-data-and-repository-checks.md). The procedure for a new build is in
[anchor-maintenance.md](../../.agents/skills/steam-enabler/references/anchor-maintenance.md); the feature is in the [spec](../../.agents/skills/steam-enabler/references/steam-client.md).
