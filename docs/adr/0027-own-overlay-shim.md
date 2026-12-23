# 0027 — Own overlay shim and keeping overlay-glfix separate

- Status: Amended by [0051](0051-load-the-overlay-in-the-game-process.md)
- Date: 2026-12-06

## Context and Problem Statement

Gluon previously built `libgluon_overlay_shim.dylib` from an external submodule's shim source
([ADR 0015](0015-steam-overlay-shim-and-gl-fix.md)). Per [ADR 0025](0025-own-steam-integration.md) and
[STEAM-INTEGRATION-PLAN.md](https://github.com/douglasjunior/gluon/blob/5dff7fb2ff825482e1743feadd8a8bab15d7ebf1/docs/STEAM-INTEGRATION-PLAN.md), phase 2 replaces that source with Gluon's own layered
implementation in `components/overlay-shim`, flips the contract to `GLUON_OVERLAY_SHIM` / `gluon_overlay_shim_*`, and
decides whether `components/overlay-glfix` merges into it or stays a separate library.

## Considered Options

- **Option 1: Layered `components/overlay-shim` + keep `components/overlay-glfix` separate.** Split the overlay shim
  into single-concern modules (logging, pure C policy, late interpose rebinding, Metal 4 present bridge, pipeline format
  variants, OpenGL present routing, input blocking, and entrypoints) and keep `libgluon_overlay_glfix.dylib` as its own
  pure-C library.
- **Option 2: Merge `components/overlay-glfix` into `components/overlay-shim`.** Fold the `dlsym` / `glBufferSubData`
  fix into `libgluon_overlay_shim.dylib` and retire `libgluon_overlay_glfix.dylib`.

## Decision Outcome

Chosen option: "Option 1: Layered `components/overlay-shim` + keep `components/overlay-glfix` separate".

1. **Layered `components/overlay-shim`:**
   - Pure decision logic (supported pixel formats, overlay shader matching, pipeline variant selection, and event-type
     blocking) lives in plain C (`overlay_policy.c`) with zero Metal or AppKit dependencies, so unit tests compile with
     `clang` and run in `scripts/smoke.sh`.
   - Metal 4 class/selector discovery (`newMTL4CommandQueue`, `signalDrawable:`, `signalEvent:value:`) is dynamic via the
     Objective-C runtime rather than compile-time Metal 4 SDK headers, so CI on macOS 15 compiles cleanly with
     `-mmacosx-version-min=15.0 -Werror=unguarded-availability-new` while Apple Silicon macOS 26+ hosts bridge D3DMetal 4
     presents seamlessly.
   - Every hook degrades gracefully without crashing when a class, selector, or symbol is missing, and all diagnostics
     flow through one logging helper (`gluon: overlay:` prefix).
2. **Keeping `components/overlay-glfix` separate:**
   - `components/overlay-glfix` is a self-contained 109-line pure-C Mach-O `dlsym` rebinding workaround for Valve's
     per-frame `glBufferSubData` flush storm, with no Objective-C, Metal, or AppKit dependencies.
   - Keeping it separate preserves independent opt-outs (`GLUON_OVERLAY_GLFIX=0` vs `GLUON_NO_OVERLAY_SHIM=1`), avoids
     coupling an already-validated component, and allows retiring it cleanly if Valve fixes its OpenGL vertex streaming.
   - Both libraries continue to be built as universal (`arm64` + `x86_64`) dylibs by `scripts/build-steam.sh`.

### Consequences

- Good: Gluon owns all overlay-shim code, structured in small single-concern files with unit-tested policy logic.
- Good: `components/overlay-glfix` stays minimal, pure C, and independently toggleable.
- Bad: Two small universal overlay dylibs remain in `dist/gluon/lib/` instead of one.

## More Information

- [steam-client.md](../../.agents/skills/steam-enabler/references/steam-client.md), [STEAM-INTEGRATION-PLAN.md](https://github.com/douglasjunior/gluon/blob/5dff7fb2ff825482e1743feadd8a8bab15d7ebf1/docs/STEAM-INTEGRATION-PLAN.md).
- [ADR 0015](0015-steam-overlay-shim-and-gl-fix.md) remains Accepted until phase 4 marks it superseded.
