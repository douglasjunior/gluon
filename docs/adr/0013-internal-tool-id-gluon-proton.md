# 0013 — Internal compatibility tool id `gluon_proton`

- Status: Amended by [0036](0036-no-migration-from-pre-release-installs.md)
- Date: 2026-11-29

## Context and Problem Statement

Steam Cloud showed "Out of Sync" and logged `Unable to resolve path with root WinMyDocuments`. Steam's macOS client only
maps Cloud path roots (`WinMyDocuments`, `WinAppDataLocal`, ...) into the compatibility prefix for tools whose name
contains "proton". The project naming rule ([0001](0001-project-scope-and-naming.md)) forbids "Proton" in artifact
names.

## Considered Options

- Keep the id `gluon` and give up Steam Cloud.
- Use an internal id containing "proton" while keeping every user-visible name "Gluon".

## Decision Outcome

Chosen option: "Hidden internal ids `gluon_proton` and `gluon_proton_wine11`". They are the `compatibilitytools.d` link
names and the keys in `manifests/*.vdf`; display names stay "Gluon" and "Gluon (Wine 11)". It is the one documented
exception to the naming rule. Whether Steam compares the key, the directory or the path was not determined (no
disassembly), so the id is used for all three. The installer removes legacy `gluon`/`gluon-wine11` links and migrates
existing mappings.

### Consequences

- Good: Steam Cloud downloads and uploads work (verified on The Witcher 3 and Hogwarts Legacy).
- Bad: a trademark word appears in an internal identifier; relies on undocumented Steam behavior.

## More Information

Commit `139de17`; [AGENTS.md](../../AGENTS.md), [CONTRIBUTING.md](../../CONTRIBUTING.md). Prefix layout:
[0014](0014-prefix-profile-layout-and-steam-registry-keys.md).
