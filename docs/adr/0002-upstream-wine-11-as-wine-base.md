# 0002 — Upstream Wine 11 with rebased Proton patches as the Wine base

- Status: Superseded by [0009](0009-codeweavers-lgpl-wine-as-wine-base.md)
- Date: 2026-11-29

## Context and Problem Statement

Gluon needs a Wine that runs on macOS (x86_64 under Rosetta 2) with winemac.drv and the Steam-related patches Proton
carries. Which Wine should be the base?

## Considered Options

- Upstream WineHQ Wine 11 plus the portable subset of Proton's patches, rebased by Gluon.
- CodeWeavers' public LGPL Wine source.

## Decision Outcome

Chosen option: "Upstream Wine 11 plus rebased Proton patches", because it is the most transparent base and is what
Proton itself follows. This was the plan for milestones M0 to M2 and the first M3 work (`wine cmd /c ver`, DXMT D3D11
and the Steam path all worked on it).

### Consequences

- Good: plain upstream source, no vendor tarball.
- Bad: no msync, so no fast synchronization on macOS; porting it to Wine 11 was judged a multi-day task
  ([PERFORMANCE.md](../PERFORMANCE.md)).
- Bad: D3D12 through D3DMetal crashed, because upstream swaps `%gs` between PE and unix code and GPTK's PE code calls
  unix functions directly.

## More Information

Reversed after a spike on 2026-11-29: see [0009](0009-codeweavers-lgpl-wine-as-wine-base.md). Upstream Wine 11 stays
available as an optional developer variant (`./scripts/build.sh --wine=upstream`).
