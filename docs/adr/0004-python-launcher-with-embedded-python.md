# 0004 — Python launcher with an embedded CPython

- Status: Superseded by [0019](0019-swift-only-launcher.md)
- Date: 2026-11-29

## Context and Problem Statement

Steam runs a compatibility tool through a launcher that implements a few verbs (`waitforexitandrun`, `run`,
`getcompatpath`, ...). Proton's own launcher is a Python script. How should Gluon's launcher be written, and what does
that mean for a user who has no developer tools?

## Considered Options

- Port Proton's `proton` Python script to macOS and keep it Python.
- Rewrite it as a compiled binary from the start.

## Decision Outcome

Chosen option: "Keep the launcher Python", because it followed Proton's design and was the fastest way to a working
launcher (`launcher/gluon`, plus `steam-compat-map.py` to edit Steam's `config.vdf`). When the setup app was planned
(see [0017](0017-swiftui-setup-app-distributed-as-dmg.md)), the app embedded a relocatable CPython
(python-build-standalone, pinned in the SBOM) behind a tiny shell wrapper, so users needed no Python of their own. The
plan already noted that a compiled port might follow.

### Consequences

- Good: fast iteration; per-game quirks and prefix repairs were written and verified in days.
- Bad: an embedded interpreter in the app, two implementations to keep in sync during the port, and a
  Python test layer.

## More Information

Replaced by the Swift port in commits `98391e9` and `3d70491`: [0019](0019-swift-only-launcher.md).
