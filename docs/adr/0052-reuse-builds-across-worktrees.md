# 0052 — Reuse builds across git worktrees, and ccache when installed

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

Work on Gluon runs in many git worktrees at once, often one per game fix. Each new worktree started with an empty
`build/`, so `./scripts/build.sh` downloaded the pinned archives again and rebuilt Wine, the x86_64 library prefixes
and GStreamer from zero, which took much longer than testing the change itself. The cached steps already record their
inputs in stamps (CONTRIBUTING.md, "Cached build steps record their inputs"), but a result could not move to another
checkout. Wine was configured with the checkout's absolute source path and `--prefix=dist/gluon`, and the prefixes'
`pkg-config` files named their absolute location. A copy of the Wine build tree would have compiled from the checkout
it came from and installed into it.

## Considered Options

- A cache folder shared by all worktrees (for example `~/Library/Caches/gluon`), holding downloads and prefixes stored
  by stamp.
- Several worktrees building in one `build/` directory chosen by a variable.
- Each cached step copies the result of another worktree whose stamp equals its own, with APFS clones, from build
  trees made independent of the checkout's path.

## Decision Outcome

Chosen option: "copy from another worktree by stamp", because it reuses the stamps every cached step already has and
keeps each worktree's `build/` its own: there is no shared state to lock, invalidate or clean, and the other worktree is
only read. APFS clones make the copy fast and take no space until a file changes. A shared build directory would let
two worktrees on different branches overwrite each other's results while they build. A shared cache folder would need
its own eviction, locking and cleanup, and adds nothing the stamps do not already decide.

A copy is taken only when every directory of a step holds the stamp, and either all of them are replaced or none is.
The Wine source and build trees are copied together, and the build tree holds its stamp only between runs of
`build.sh`, so a worktree never copies trees that are still being written. Reuse needs build trees that do not name their checkout, so this change makes Wine's configure, the prefixes'
`pkg-config` files and the staging of their libraries independent of the checkout's path. What is reused, how each
part stays relocatable and how to turn it off is in [BUILDING.md](../BUILDING.md), "Worktrees and the compiler cache".

Alongside it, `build.sh` compiles through [ccache](https://ccache.dev) when it is installed. Copying covers a worktree
whose inputs equal another's. ccache covers the common case where they differ by a patch: Wine is extracted and
configured again, but only the files the patch changes are compiled. Compilers are routed through links on `PATH`, so
no build configuration names ccache and its presence is not an input of any stamp.

Measured on an Apple M5 (macOS 27.2), `./scripts/build.sh` of the cx variant, while other sessions used the machine:

| Build | Time |
| --- | --- |
| New worktree, nothing to reuse (the build before this change) | 28 min 16 s, one run |
| New worktree on the same commit as one that had built | 35 s to 47 s, three runs (prefixes, Wine and Dobby copied; components, launcher and `make install` run) |
| Wine from a fresh tree after a patch changed, with ccache | 3 min 37 s, one run (9,747 of 9,748 compiles from the cache) |

### Consequences

- Good: a new worktree builds `dist/gluon` from another worktree's results in under a minute, and a Wine rebuild after
  a patch change takes minutes with ccache.
- Good: reuse is as correct as the stamps: a worktree with other inputs never matches.
- Bad: correctness depends on every stamp recording every input. That rule existed already, but now a missing input
  also reaches other worktrees.
- Bad: the first build after this change rebuilds Wine and the prefixes once, because their stamps changed.
- Neutral: ccache's cache lives outside the repository and is shared by every checkout; `ccache -C` empties it.

## More Information

[docs/BUILDING.md](../BUILDING.md), "Worktrees and the compiler cache".
