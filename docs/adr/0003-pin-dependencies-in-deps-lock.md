# 0003 — Pin dependencies in a custom `deps.lock` file

- Status: Superseded by [0020](0020-pin-dependencies-with-submodules-and-sbom.md)
- Date: 2026-11-29

## Context and Problem Statement

The build downloads many inputs (Wine sources, DXMT, DXVK, vkd3d-proton, GnuTLS, nettle, the Steam enabler, Dobby).
Every one must be pinned so builds are reproducible and auditable.

## Considered Options

- A single pin file in the repository, read by the scripts.
- Git submodules plus a standard bill of materials.

## Decision Outcome

Chosen option: "A single `deps.lock` pin file", a `|`-separated text file parsed with `awk`, because it was the quickest
way to get every dependency pinned during the first milestones.

### Consequences

- Good: simple, no tooling needed.
- Bad: it cannot be validated, and it was not the only source of truth: URLs and SHA-256 values were duplicated by hand
  in several build scripts.

## More Information

Replaced in commit `358b845` by [0020](0020-pin-dependencies-with-submodules-and-sbom.md).
