---
name: lsteamclient-patches
description: How to add, change or rebase a patch in Gluon's patches/lsteamclient series on Valve's Proton lsteamclient, and how its macOS build and missing-interface report fit in. Use when a game reports a missing Steamworks interface, after a Steam or Proton update, or when changing overlay loading, callback forwarding, status_report.c or any patches/lsteamclient file.
---

# lsteamclient patches

Owning docs: [patches/lsteamclient/README.md](../../../patches/lsteamclient/README.md) (series rules, rebase onto a new
Proton commit, the generated-style patch 0008), the spec's "`lsteamclient`" section for the required behaviors and the
missing-interface contract ([STEAM-INTEGRATION-SPEC.md](../../../docs/STEAM-INTEGRATION-SPEC.md#lsteamclient)), ADRs
0026, 0033 and 0035. Each patch's own `What:` / `Why:` header says what it does; do not keep a second list.

## Adding or changing a patch

1. `./scripts/prepare-lsteamclient.sh --print-tree` prints the assembled, patched tree. To change patch N, rebuild the
   tree from the patches before N (copy the base, apply them in order); to add one, start from the full tree.
2. Copy that tree to `a/` and `b/`, edit `b/`, and from their parent run `diff -ruN a b`, so paths read `a/<file>` and
   `b/<file>` (applied with `-p1`).
3. Prepend the header: `What:` (one line) and `Why:` (the requirement, citing the spec or an ADR), then a blank line.
4. One behavior per patch. A bug in an earlier Gluon patch is fixed in that patch, not by a follow-up patch. A new
   patch takes the next free number: `NNNN-macos-<behavior>.patch`.
5. macOS-only code in files shared with other platforms goes under `#ifdef __APPLE__` (see 0004, 0005, 0009).
6. `./scripts/prepare-lsteamclient.sh` must apply the whole series with `--fuzz=0`; then `./scripts/build.sh` (`components/lsteamclient/Makefile` rebuilds
   `lsteamclient.so` from what changed), `./scripts/smoke.sh` (its
   `lsteamclient missing-interface report` item) and `./scripts/lint.sh`.
7. Validate through Steam any change to loading, callbacks or interface wrappers; update the spec when a required
   behavior changes.

## A game reports a missing interface

1. `scripts/steam-interfaces.sh` compares the interface versions the installed `steamclient.dylib` exports with those
   the lsteamclient source wraps (read-only). A version in its "Unwrapped" list is a candidate, not proof that a game
   uses it.
2. Measure the new version's vtable on the macOS client and record it in the spec, then add a binding patch in the
   generator's pattern (the README's 0008 section is the model).

## Pitfalls

- Never edit `third_party/wine-cx/dlls/lsteamclient/` or the assembled tree: `prepare-lsteamclient.sh` overwrites them.
  Never commit Proton sources, an assembled tree or a built `.so`.
- Never apply a patch with fuzz or `--force`; regenerate it against its predecessors.
- A new compat source of `lsteamclient.so` goes in `components/lsteamclient/Makefile`; headers are tracked by its
  dependency files.
- The missing-interface reporter (`components/lsteamclient/status_report.c`) writes through
  `components/shared/gluon_status_jsonl.h`, the same writer as the enabler. Changing its stderr line or JSON fields
  means changing the spec, the app reader (`GluonCore/Domain/SteamCompatibilityStatus.swift`) and the smoke check
  (`check_missing_interface` in `scripts/smoke.sh`) together. It must never block, abort or fail the game on an I/O
  error.
