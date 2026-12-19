# 0021 — Content-addressed prebuilt runtime published as GitHub pre-releases

- Status: Amended by [0035](0035-steam-build-data-and-repository-checks.md), [0057](0057-downloaded-runtimes-and-per-game-variant.md), [0062](0062-runtimes-and-app-released-separately.md)
- Date: 2026-11-30

## Context and Problem Statement

A release took about 46 minutes on GitHub Actions, roughly 43 of them compiling Wine and the Windows-side components. The Swift
app builds in about a minute, yet an app-only release rebuilt everything.

## Considered Options

- Build everything on every release.
- Cache the build with `actions/cache` (entries are evicted after 7 days without use, and releases are rarer).
- Build with SwiftPM or Xcode (cannot build Wine or MinGW PE DLLs).
- A versioned runtime artifact, identified by an input hash, stored as a GitHub pre-release (the model used by Whisky's
  "Wine Libraries" and similar projects).

## Decision Outcome

Chosen option: "Content-addressed runtime". `scripts/runtime-hash.sh` hashes the runtime inputs (SBOM components, submodule
commits, `patches/wine-cx`, runtime parts of `components/`, build scripts, `RUNTIME_FORMAT`). The runtime (`dist/gluon` as left
by `build.sh`, unstripped and not relocated, without GPTK) is published by `scripts/runtime-artifact.sh` as a pre-release
`runtime-<hash12>` with a `.tar.zst`, a checksum and a CycloneDX SBOM. `runtime.yml` publishes it when inputs change on
`main`; `release.yml` fetches it when it exists and builds it first when it does not, so an app-only release takes minutes.
Staging, stripping and the Swift launcher are not inputs and stay in the app release. Bump `RUNTIME_FORMAT` to force a rebuild.

### Consequences

- Good: app-only releases in minutes; runtimes never evicted; every release can state what it contains.
- Bad: more moving parts (hash, workflows, extra releases in the repository's list); tags created by `GITHUB_TOKEN` do not
  trigger workflows, so `release.yml` ignores `runtime-*` tags.

## More Information

Commit `f8c9eb3`. Operating notes: "CI and releases" in [BUILDING.md](../BUILDING.md).
