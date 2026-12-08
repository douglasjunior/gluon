# 0020 — Pin dependencies with git submodules and a CycloneDX SBOM

- Status: Accepted (supersedes [0003](0003-pin-dependencies-in-deps-lock.md))
- Date: 2026-11-30

## Context and Problem Statement

`deps.lock` could not be validated and its URLs and hashes were duplicated by hand across scripts. Gluon needs a single
source of truth for pins, license information for the shipped app, and automatic update proposals.

## Considered Options

- Keep `deps.lock` and add checks.
- A custom manifest format.
- Existing standards: git submodules for git dependencies, a CycloneDX 1.6 SBOM for downloaded archives.

## Decision Outcome

Chosen option: "Standards". Git dependencies (the Steam enabler's source, `third_party/dobby`) are submodules pinned by
commit. Archives (Wine, DXMT, DXVK, vkd3d-proton, nettle, GnuTLS) are components in `sbom.cdx.json`, each with version,
URL, SHA-256 and license. Scripts read pins only through `scripts/deps.sh` (`get`, `fetch`, `check`, `hash`, `sync`,
using `jq`). CI validates the SBOM with the CycloneDX CLI and runs `deps.sh check`; Dependabot tracks submodules and
GitHub Actions. SwiftPM or Xcode are not an option for the C side: Wine uses autotools and cross-compiles PE DLLs with
MinGW, which no Apple build tool covers.

### Consequences

- Good: validated pins, SBOM doubles as license inventory and as the app's source offer, automatic update PRs.
- Bad: a Dependabot submodule bump moves only the gitlink; someone must run `scripts/deps.sh sync` and commit the SBOM.

## More Information

Commit `358b845`. [BUILDING.md](../BUILDING.md), [CONTRIBUTING.md](../../CONTRIBUTING.md).
