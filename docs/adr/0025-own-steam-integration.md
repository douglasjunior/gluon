# 0025 — Gluon's own Steam integration (enabler, overlay shim, lsteamclient patches)

- Status: Accepted
- Date: 2026-12-06

## Context and Problem Statement

Gluon builds its enabler, its overlay shim and its macOS changes to `lsteamclient` from an external submodule
([0008](0008-steam-integration-via-external-enabler-and-lsteamclient.md),
[0015](0015-steam-overlay-shim-and-gl-fix.md)). Gluon uses a small part of that tree: most of the enabler serves
features Gluon does not ship, its build needs a Python code generator, which Gluon otherwise avoids
([0019](0019-swift-only-launcher.md)), and Gluon's build depends on the internal layout of another project
(`prepare-lsteamclient.sh` parses its `fetch.sh`). Gluon wants to be independent: to own every line it ships, change it
on its own schedule and hold it to the project's standards ([0024](0024-layered-source-layout.md)).

## Considered Options

- Keep the submodule and follow upstream.
- Copy the parts Gluon uses into the repository and maintain the copy.
- Write Gluon's own implementation of the parts Gluon needs, from a behavior specification, in phases.

## Decision Outcome

Proposed option: "Write Gluon's own implementation", because only it gives independence. A copy would still be another
project's code and design, with its unused features and its build. The work follows
[STEAM-INTEGRATION-PLAN.md](https://github.com/douglasjunior/gluon/blob/5dff7fb2ff825482e1743feadd8a8bab15d7ebf1/docs/STEAM-INTEGRATION-PLAN.md):

0. measure on a real Steam which features Gluon needs, and write a behavior specification;
1. Gluon's own patch series on Proton's `lsteamclient`, pinned in `sbom.cdx.json`;
2. Gluon's own overlay shim;
3. Gluon's own enabler, limited to the measured feature set, designed for Steam updates (per-feature degradation,
   failures visible in Gluon.app, anchor database and fixtures owned by Gluon);
4. removal of the submodule.

Implementations are written from the specification and public sources, without reading the submodule. Each phase
replaces a piece only after the replacement passes the same validation as the original, and gets its own ADR for the
choices it makes. This ADR becomes Accepted when phase 0 confirms the scope.

### Consequences

- Good: Gluon owns all the code it ships; the enabler shrinks to what Gluon uses; no Python in the build; one set of
  standards and tests across the project.
- Bad: Gluon alone tracks Steam client changes that affect the enabler and the overlay shim, and pays the initial cost
  of phases 0 to 3.
- Bad: until phase 4 the project carries both the submodule and the new components.

## More Information

Supersedes nothing yet. When the phases land, [0008](0008-steam-integration-via-external-enabler-and-lsteamclient.md)
and [0015](0015-steam-overlay-shim-and-gl-fix.md) are marked `Superseded by` the ADRs of phases 1 to 3.
