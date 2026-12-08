---
name: code-comments
description: When and how to write comments in Gluon's C, Objective-C, Swift and shell code - the why rather than the what, ownership of process-lifetime state, locks, assumptions about Steam, Wine, dyld or Metal, failure semantics, and no history or build-specific numbers. Use when adding, editing or reviewing comments, doc comments, script headers or usage text.
---

# Code comments

Comments are English (CONTRIBUTING.md, "Conventions") and describe the code as it is now, for a reader who never saw
its history. Commits carry the history; ADRs carry the reasons for decisions.

## Write

- The **why**: the reason, invariant, ordering constraint or external fact the code relies on. Model:
  the comment on hooking inside dyld's add-image callback in `components/enabler/core/enabler_init.c`.
- **Ownership and lifetime** of process-lifetime state (who initialises it, who writes it, why it is file-level), as
  in `components/enabler/core/enabler_hooks.h`. A returned buffer says who frees it; a borrowed pointer says so.
- **What a lock guards**, next to the lock, and why a call is made outside it.
- **Assumptions about systems Gluon does not control** (Steam's processes and structures, dyld callback timing, the
  ObjC runtime, Metal, Wine and `winemac.drv`) where they are used, and what the code does when one fails.
- **Failure semantics** of functions that can fail: what is left behind (rolled back, nothing changed), as in
  `components/overlay-shim/objc_hook.h` and `enabler_hooks.h`.
- A public C function: a short contract comment above its declaration in the header. Keep the style of the file.
- Swift: `///` only when the contract is not obvious from the name and signature; `// MARK:` to separate pure decisions
  from effects (`GluonKit/Environment/Quirks.swift`).
- Shell: every script starts with a purpose line, a `Usage:` line, the environment it reads and any deliberate
  deviation (the "No `set -e` on purpose" line in `scripts/smoke.sh`); the help text lives once, in `usage()`.
  Helpers in `scripts/lib/common.sh` start with their signature (`# require_tool <tool> [message]: ...`).
- A suppression (`# shellcheck disable=`, `// swiftlint:disable:next`, `NOLINT`) carries its reason next to it.

## Do not write

- What the code does line by line; prefer a named function or constant over a comment that explains a block.
- History: "now", "previously", "fixed", "was crashing because", dates, names. A diagnosis worth keeping goes to
  `docs/STATUS.md` ("Diagnoses worth keeping") or an ADR.
- `TODO`, `FIXME`, commented-out code. Pending work goes to `docs/STATUS.md`.
- Steam build ids, offsets, addresses, strides or immediates: they live only in the anchor files and tests. Describe
  the structure instead ("the byte-sized flag read before the first call").
- A restatement of a fact owned elsewhere (a doc, a constant, another comment): point to it.

## Before committing

- Re-read every comment next to changed code; a comment that no longer holds is a bug.
- Wrap comments at 120 columns. `.clang-format` (checked by `./scripts/lint.sh`) enforces it in native code;
  `.swiftlint.yml` ignores comments, so in Swift it is up to you.
