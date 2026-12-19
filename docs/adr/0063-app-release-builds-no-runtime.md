# 0063 — The app release builds no runtime

- Status: Accepted
- Date: 2026-12-19

## Context and Problem Statement

`release.yml` called `runtime.yml` before it built the DMG, so a release built any runtime whose input hash had no
release yet ([0021](0021-content-addressed-prebuilt-runtime.md)). Since [0057](0057-downloaded-runtimes-and-per-game-variant.md)
the DMG holds no runtime: the app downloads the runtimes through the catalog that a push to `main` publishes. The
release's runtime job had a concurrency group of its own, so a release published while `main`'s build of the same
hash was running built both runtimes a second time, for hours, only to lose the publish race (v0.3.2: runs 50437211184
and 50437646335).

## Considered Options

- Keep the runtime job and share `main`'s concurrency group.
- Remove the runtime job from `release.yml`.

## Decision Outcome

Chosen option: "Remove the runtime job from `release.yml`", because the DMG does not need a runtime. A push to `main`
stays the only run that builds and publishes runtimes, each variant only when its input hash changes, and a release
builds only the DMG. `runtime.yml` no longer has a `workflow_call` trigger, and its build jobs share one concurrency
group per variant and hash.

### Consequences

- Good: a runtime is built once, by the push that changed its inputs; a release takes minutes.
- Bad: an app that needs a runtime from a merge must be released after that merge's `Runtime` run has published it
  ([RELEASING.md](../RELEASING.md)).

## More Information

Amends [0021](0021-content-addressed-prebuilt-runtime.md), whose release built a missing runtime first. Number 0062 was
used by a reverted ADR and stays unused.
