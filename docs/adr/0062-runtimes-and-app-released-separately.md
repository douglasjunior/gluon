# 0062 — Runtimes and the app are released separately, and only from releases

- Status: Accepted
- Date: 2026-12-19

## Context and Problem Statement

Gluon.app embeds no runtime: it installs the `cx` and `arm64` runtimes that the signed runtime catalog lists
([0057](0057-downloaded-runtimes-and-per-game-variant.md)). `runtime.yml` built the runtimes whose input hash had no
release on every push to `main` and then published the catalog, so a merge reached every installed Gluon at its next
"Check for updates", with no release notes and no moment chosen by the maintainer. A merge that changes a runtime
input also cost a build of about an hour for `cx` and several hours for `arm64`, with no release in sight. `release.yml`
called `runtime.yml` before building the DMG, which needs no runtime, so an app release published while `main`'s
build of the same hash was running started a second build of both runtimes with its own concurrency group: hours of
macOS runners for a build that only loses the publish race (v0.3.2, runs 50437211184 and 50437646335).

## Considered Options

- Keep publishing from `main`, and make `release.yml` wait for `main`'s runtime build instead of starting its own.
- Release the runtimes and the app separately: a runtime release builds and publishes the runtimes and the catalog,
  an app release builds only the DMG, and nothing is published on a push.
- One release builds both the runtimes and the DMG.

## Decision Outcome

Chosen option: "Release the runtimes and the app separately", because what installed apps download is then always a
release the maintainer published, with its notes, and each kind of release does only its own work.

- **Runtime release:** a GitHub release tagged `runtime-vX.Y.Z`. `runtime.yml` runs on its `prereleased` and `released`
  events and on nothing else that publishes. It builds the runtime of each variant whose input hash has no release yet
  and publishes it as before ([0021](0021-content-addressed-prebuilt-runtime.md): the content-addressed pre-release
  `runtime-<variant>-<hash12>`, so unchanged runtimes are reused and a rerun builds nothing). Then it writes and signs
  the catalog for the hashes of the released commit:
  - a pre-release gets the signed `runtimes.json` and `.sig` as its own assets, for testing with
    `GLUON_RUNTIME_CATALOG`; the catalog that installed apps read does not change;
  - a release (published as one, or a pre-release turned into one) replaces the assets of `runtime-catalog`, the
    catalog every Gluon.app reads.
- **App release:** a GitHub release tagged `vX.Y.Z`. `release.yml` builds, signs and notarizes the DMG and never builds
  a runtime. It ignores `runtime-*` tags.
- **Push and pull request:** `ci.yml` only. No runtime is built or published.
- **Manual run of `runtime.yml`:** builds the runtimes whose hash has no release and keeps them as workflow artifacts;
  it publishes nothing.
- **Sequence:** the catalog's sequence is the time the catalog job runs, so the catalog of the latest runtime release
  always wins. Running the catalog job of an older runtime release again is how the maintainer rolls installed apps
  back to its runtimes.
- **Concurrency:** builds wait in one group per variant and hash. GitHub cancels an older waiting job of a group when a
  newer one comes; the newer one does the same work. The catalog job checks that every runtime of its hashes is
  published and fails when one is not, so a runtime release never ends without its catalog in silence.

The catalog's trust model (Ed25519 signature, a sequence that only grows, the archive's SHA-256, the notarization
checks) and the app are unchanged.

### Consequences

- Good: installed apps get a runtime only when the maintainer publishes a runtime release, with notes.
- Good: merges and app releases start no runtime build; a runtime is built once per input hash.
- Good: a pre-release can be tested by the maintainer through Steam before users get it.
- Bad: a fix in a runtime needs a runtime release to reach users, and a change that needs a new runtime and a new app
  together needs both releases, the runtime one first.
- Bad: the app and the runtimes have version numbers of their own.

## More Information

Amends [0021](0021-content-addressed-prebuilt-runtime.md) (`release.yml` no longer builds a missing runtime first) and
[0057](0057-downloaded-runtimes-and-per-game-variant.md) (the catalog comes from a runtime release, not from a push to
`main`). Procedure: [RELEASING.md](../RELEASING.md). Workflows: [BUILDING.md](../BUILDING.md#ci-and-releases).
