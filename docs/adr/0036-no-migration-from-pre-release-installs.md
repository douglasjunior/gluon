# 0036 — No migration from pre-release installs

- Status: Accepted
- Date: 2026-12-09

## Context and Problem Statement

`SteamSetup` carried migration steps for installs made by earlier development builds: the tool ids `gluon` and
`gluon-wine11` (links and `config.vdf` mappings, [0013](0013-internal-tool-id-gluon-proton.md)), an `Info.plist` backup
kept inside `Steam.app`, and the signature files of the earlier enabler in their own folder under
`~/Library/Application Support/` ([0028](0028-own-enabler.md)). Gluon has no users yet, so these steps only protect
development machines, while they add code paths, tests and the name of a third-party project to the setup.

## Considered Options

- Keep the migration until 0.3.0.
- Remove it now and treat any older development install as something to undo by hand.

## Decision Outcome

Chosen option: "Remove it now". Setup knows only the current layout: the ids `gluon_proton` and `gluon_proton_wine11`,
the `Info.plist` backup in Gluon's own folder and the anchors in `Paths.installedAnchorsDir`. It amends
[0013](0013-internal-tool-id-gluon-proton.md) (the installer no longer removes or renames the old ids),
[0022](0022-setup-steps-native-in-swift.md) (`registerTool` has no legacy cleanup) and [0028](0028-own-enabler.md)
(`SteamSetup` no longer removes the older signature files).

### Consequences

- Good: less setup code and fewer tests; the setup names no other project.
- Bad: a machine that ran a development build keeps the old links, mappings, backup or signature files; run Restore
  Steam with that build, or remove them by hand, before installing.
- Any later migration, once Gluon has users, needs its own ADR.

## More Information

[STATUS.md](../STATUS.md), [setup-flows skill](../../.agents/skills/setup-flows/SKILL.md).
