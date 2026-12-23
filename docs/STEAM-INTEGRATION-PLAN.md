# Gluon's own Steam integration: how it was done (historical)

This plan is complete; the note is kept because ADRs 0025 to 0028 link to it. The decision and its reasons are in
[ADR 0025](adr/0025-own-steam-integration.md), the behavior the code implements is in
[steam-client.md](../.agents/skills/steam-enabler/references/steam-client.md), and the current state is in [STATUS.md](STATUS.md).

## Goal

Gluon used to build three pieces of its Steam integration from an external submodule. The goal was independence: every
line Gluon ships is code Gluon owns, can change on its own schedule and maintains to the project's standards. Each piece
was replaced only after its replacement passed the same validation through Steam.

| Piece | Now |
|---|---|
| Enabler (`libgluon_enabler.dylib`) | `components/enabler`, only the features Gluon needs ([0028](adr/0028-own-enabler.md)) |
| Overlay shim (`libgluon_overlay_shim.dylib`) | `components/overlay-shim` ([0027](adr/0027-own-overlay-shim.md)) |
| lsteamclient macOS changes | Gluon's patch series on Proton's `lsteamclient` in `patches/lsteamclient` ([0026](adr/0026-own-lsteamclient-patches.md)) |

## How the code was written

1. **Specification first.** Phase 0 measured on a real Steam what Steam and the game need, in terms of observable
   behavior and public interfaces, and wrote it down as `STEAM-INTEGRATION-SPEC.md`.
2. **Implementation from the specification only**, without reading the submodule's sources.
3. **The project's quality bar**: layered sources, unit and fixture tests, an ADR for each significant choice.

## Phases

0. Measure and specify (no shipped code).
1. lsteamclient patches owned by Gluon.
2. Gluon's overlay shim.
3. Gluon's enabler, with per-feature degradation and the status file.
4. Remove the submodule, update the SBOM, the runtime hash inputs and the docs, and mark ADRs 0008 and 0015 superseded.

All five are done. The risks that remain (Steam updates breaking the enabler's anchors, Apple or Valve changes breaking
the overlay) are tracked in [STATUS.md](STATUS.md) and handled as [anchor-maintenance.md](../.agents/skills/steam-enabler/references/anchor-maintenance.md)
describes.
