# 0032 — Apple Game Porting Toolkit (D3DMetal) is never redistributed

- Status: Accepted
- Date: 2026-12-07

## Context and Problem Statement

D3DMetal, part of Apple's Game Porting Toolkit (GPTK), is the primary Direct3D 12 backend on macOS, but it is
proprietary and its license does not permit redistribution. Several existing documents and ADRs referenced an uncreated
ADR `0007` for this policy (and a gitignored local draft under `*d3dmetal*` was never tracked). This ADR formally
records the policy with today's date.

## Considered Options

- Bundle D3DMetal or fetch it from a third-party mirror.
- Omit Direct3D 12 support entirely.
- Require users to download GPTK from Apple with their own Apple ID and import it locally.

## Decision Outcome

Chosen option: "Require users to download GPTK from Apple and import it locally." `scripts/import-gptk.sh` and
`Gluon.app`'s DirectX 12 step extract D3DMetal from the user's own Apple-signed GPTK DMG (`codesign -R="anchor apple"`)
into `dist/gluon/lib/gptk/` (development layout, gitignored) or `~/Library/Application Support/gluon/gptk` (for the
signed `Gluon.app`, so the bundle is never modified).

Enforcement: `.gitignore` excludes `*D3DMetal*`, `*d3dmetal*`, and `lib/gptk/`; `scripts/lint.sh`
(`proprietary-binaries`) forbids `d3dmetal`/`crossover` paths and tracked binary files in git; and
`scripts/package-app.sh` audits the app and DMG and fails the build if any GPTK/D3DMetal file is present.

### Consequences

- Good: zero proprietary Apple binaries in git, the prebuilt runtime, or `Gluon.app`; users choose GPTK 3.0 or 4.0.
- Bad: Direct3D 12 requires a manual import step by the user and is unavailable on the optional Wine 11 variant
  ([0009](0009-codeweavers-lgpl-wine-as-wine-base.md)).

## More Information

[LICENSES.md](../LICENSES.md), [BUILDING.md](../BUILDING.md), [0001](0001-project-scope-and-naming.md),
[0006](0006-graphics-backend-per-direct3d-api.md), [0017](0017-swiftui-setup-app-distributed-as-dmg.md).
