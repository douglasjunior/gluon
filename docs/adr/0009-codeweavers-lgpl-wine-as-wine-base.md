# 0009 — CodeWeavers' LGPL Wine source as the default Wine base

- Status: Amended by [0056](0056-native-arm64-variant-with-fex.md) (supersedes [0002](0002-upstream-wine-11-as-wine-base.md))
- Date: 2026-11-29

## Context and Problem Statement

On upstream Wine 11, D3D12 through D3DMetal crashed and there was no msync. A diagnosis showed GPTK's PE DLLs fill a
dispatch table through unix call 0 and then call unix function pointers directly from PE code, with no Wine
transition. That only works where, on macOS, `%gs` is never swapped between PE and unix code, which is CodeWeavers'
model; upstream swaps it on every syscall, so any pthread/libc call from PE context reads `%gs:0 == 0` and faults. This is
a property of the Wine base, not of winemac.drv, so exporting more symbols cannot fix it.

## Considered Options

- Stay on upstream Wine 11 and write a wrapper layer for GPTK, plus port msync (judged a multi-day task: the patch does
  not apply to Wine 11's reworked server and sync code).
- Use CodeWeavers' public LGPL Wine source tarball (26.3.0, Wine 11.0-based).

## Decision Outcome

Chosen option: "CodeWeavers' LGPL Wine 26.3.0", because it already carries msync and the macOS `%gs` model D3DMetal needs,
and exports `macdrv_functions` natively. Only the public LGPL **source** tarball is used (pinned by SHA-256 in
`sbom.cdx.json`, built from `third_party/wine-cx`); no CrossOver binaries are used or redistributed. Gluon's only
changes are in `patches/wine-cx/`.

Upstream Wine 11 stays buildable as an optional developer variant ("Gluon (Wine 11)", `./scripts/build.sh --wine=upstream`),
not shipped in the app: no msync, no D3DMetal, and the launcher falls back automatically.

### Consequences

- Good: D3D12 via D3DMetal passes; about +19% FPS from msync on Little Nightmares; fewer patches to maintain.
- Bad: tied to CodeWeavers' release cadence and tarball URL; the "no CrossOver" rule in [0001](0001-project-scope-and-naming.md)
  holds only for binaries, and `crossover` still appears as Wine's profile name ([0014](0014-prefix-profile-layout-and-steam-registry-keys.md)).

## More Information

Commit `9d64aa4`. [ARCHITECTURE.md](../ARCHITECTURE.md) (Wine variants), historical `%gs` diagnosis in
[STATUS.md](../STATUS.md), benchmarks in [PERFORMANCE.md](../PERFORMANCE.md).
