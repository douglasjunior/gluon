# 0001 — Project scope, reuse of existing work and naming

- Status: Accepted
- Date: 2026-11-29

## Context and Problem Statement

Valve's Proton makes Windows games selectable in the Linux Steam client, but nothing equivalent exists for the native
macOS Steam client on Apple Silicon that is both open source and independent of a commercial product. NotProton shows
that the macOS client can be made to list compatibility tools, but it depends on CrossOver. What should Gluon be, what
should it reuse, and what is out of scope?

## Considered Options

- Rewrite a Proton-like stack from scratch.
- Reuse existing open-source building blocks (Wine, Proton's lsteamclient and launcher design, NotProton's enabler,
  DXMT, DXVK, vkd3d-proton) and glue them together for macOS.
- Wrap CrossOver, as NotProton does.

## Decision Outcome

Chosen option: "Reuse existing building blocks", because rewriting Proton from scratch is far more work than gluing parts together, and every needed piece
already exists. Gluon is a compatibility tool for **single-player Windows games on Apple Silicon Macs**, selectable as
"Gluon" in the **native macOS Steam client**, with **no dependency on CrossOver**.

- Out of scope: anti-cheat (EAC, BattlEye, VAC) and multiplayer.
- Everything is open source, except the one thing that cannot be (D3DMetal, see [0032](0032-gptk-import-only-no-redistribution.md)).
- Naming: artifact names never contain "Proton", "Steam", "Mac" or "Apple" (third-party trademarks); the project,
  repository, binaries and directories are `gluon`, and the name shown in Steam's picker is "Gluon". The single
  documented exception is the hidden internal tool id, see [0013](0013-internal-tool-id-gluon-proton.md).
- Steam Linux Runtime and pressure-vessel (Linux-only) are dropped. fsync/esync (Linux futex) are replaced by msync
  ([0010](0010-msync-on-by-default.md)).
- Documentation, code comments, commit messages and script output are in English (exceptions: the pt-BR README and the
  app's pt-BR localization).

### Consequences

- Good: a small amount of original code; each component keeps improving upstream.
- Good: clear legal footing (see [0011](0011-license-gpl-3-or-later.md)).
- Bad: Gluon inherits the quirks and release cadence of several upstream projects, and must keep up with Steam's macOS
  client internals.

## More Information

- [Proton](https://github.com/ValveSoftware/Proton), [NotProton](https://github.com/NotProtonNot/NotProton),
  [DXMT](https://github.com/3Shain/dxmt), [DXVK](https://github.com/doitsujin/dxvk),
  [vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton).
- Project documents: [ARCHITECTURE.md](../ARCHITECTURE.md), [LICENSES.md](../LICENSES.md).
