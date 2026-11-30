# 0010 — msync enabled by default

- Status: Accepted
- Date: 2026-11-29

## Context and Problem Statement

Proton uses fsync/esync, which depend on Linux futexes. Wine on macOS needs a different fast synchronization primitive,
or every wait goes through a wineserver round trip.

## Considered Options

- No fast sync (stock wineserver).
- Port msync (Mach semaphores) to upstream Wine 11.
- Use msync as shipped by the CodeWeavers Wine base ([0009](0009-codeweavers-lgpl-wine-as-wine-base.md)) and enable it.

## Decision Outcome

Chosen option: "msync on by default". The launcher sets `WINEMSYNC=1` (`GLUON_MSYNC=0` or the app's "Faster
multithreading" toggle turns it off; an explicit `WINEMSYNC` wins). Measured A/B/C runs showed about +19% FPS on Little
Nightmares with a steadier minimum, and results within noise on the other titles; no crashes were observed.

### Consequences

- Good: faster synchronization-heavy games at no cost to the user.
- Bad: only on the default Wine variant; the upstream variant has no msync. Evidence is a handful of single runs.

## More Information

[PERFORMANCE.md](../PERFORMANCE.md) (Wine base A/B/C), [CONFIGURATION.md](../CONFIGURATION.md).
