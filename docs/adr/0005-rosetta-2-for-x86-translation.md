# 0005 — Rosetta 2 for x86 translation, FEX as a future option

- Status: Amended by [0056](0056-experimental-arm64-variant-with-fex.md)
- Date: 2026-11-29

## Context and Problem Statement

Windows games are x86 code. On Apple Silicon something has to translate it. Options differ in speed, maturity and
what must be shipped.

## Considered Options

- Rosetta 2 with an x86_64 Wine.
- A native arm64 (`arm64ec`) Wine with FEX-Emu.

## Decision Outcome

Chosen option: "Rosetta 2 by default; FEX as a planned per-game option (`GLUON_ARCH=fex`)". Rosetta uses hardware
assisted TSO memory ordering, translates Wine's own Mach-O code ahead of time and needs nothing to be shipped. FEX needs
4 KiB guest pages while macOS arm64 uses 16 KiB pages, and is not production-ready on macOS. Full Rosetta is only
guaranteed through macOS 27.

### Consequences

- Good: works today, nothing extra to ship; the setup app installs Rosetta on request.
- Bad: game code is translated by Rosetta's JIT; a native arm64 stack (the roadmap's "M7") could be faster but is
  unproven. The dependency on Rosetta has a stated end date.

## More Information

[PERFORMANCE.md](../PERFORMANCE.md) ("Stack decision"), roadmap in [STATUS.md](../STATUS.md).
