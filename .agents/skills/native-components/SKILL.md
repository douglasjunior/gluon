---
name: native-components
description: Rules and checks for Gluon's C and Objective-C code that runs inside Steam, Wine or games (enabler, overlay shim, overlay GL fix, overlay loader, lsteamclient status report, steam-shim bridge, components/shared) - never breaking the host process, exported symbols, locks, shared helpers, Makefiles, formatting and unit tests. Use when writing, editing or reviewing any .c, .m or .h file under components/ or a component Makefile.
---

# Native components

Owning docs: [BUILDING.md](../../../docs/BUILDING.md) ("Native and Swift tests": Makefiles, `make test`, `make tidy`,
`.clang-format`), [ARCHITECTURE.md](../../../docs/ARCHITECTURE.md) (what each component is), the spec for what each
must do, CONTRIBUTING.md ("Writing code").

## Rules that are not checked automatically

- **Never take the host down.** These libraries run in `steam_osx`, the Steam Helper and the game. A failure disables
  only that feature, logs once and lets the host continue; a missing class, symbol or format degrades the feature.
  Pointers read from Steam's memory are checked before they are followed (see
  `components/enabler/features/compat_webui_layout.h`).
- **Pure decisions apart from effects.** Logic that needs no hooks, dyld or ObjC runtime lives in its own file and is
  unit-tested (in the enabler: the `PURE_SRCS` list of `components/enabler/Makefile`; in the shim:
  `overlay_policy.m`, `ptr_ring.h`).
- **One helper per pattern.** Before writing one, search `components/` for: status lines
  (`components/shared/gluon_status_jsonl.h`), Mach-O symbol rebinding (`components/shared/macho_rebind.h`, used by
  the shim and the GL fix), test asserts (`components/shared/gluon_test.h`), all-or-nothing C hooks
  (`enabler_install_hooks`), ObjC hooks (`gluon_objc_hook_method`, `gluon_objc_hook_class`), bounded file reads
  (`core/enabler_io.h`), pointer rings (`overlay-shim/ptr_ring.h`).
- **Hook state** lives in one file-level struct per feature, because hooks cannot receive a context
  (`core/enabler_hooks.h` explains why). No other cross-file globals.
- **Locks.** Shared state is atomic or guarded by one lock declared next to it. Never call a foreign IMP, a Steam
  callback, `dlopen` or Dobby while holding a lock.
- **Named limits.** Capacities and bounds are named constants (shim: `overlay-shim/overlay_limits.h`); a full table
  drops or evicts and logs once (`gluon_overlay_log_overflow_once`). Steam build data lives only in the anchor files.
- **One log helper per component:** `gluon_log_info/warn/error` in the enabler (`core/enabler_log.h`),
  `gluon_overlay_log` in the shim (`overlay_log.h`, a wrapper of `components/shared/gluon_log.h`, which the overlay
  loader uses directly). No direct `fprintf(stderr, ...)` or `NSLog` from feature code.

## Exports

Each dylib builds with `-fvisibility=hidden` and an explicit export list in its Makefile; the enabler and the GL fix
export nothing, the shim exactly its two entry points. A new entry point changes the Makefile flags and
`check_dylib_exports` in `scripts/lint.sh` together, and is marked `__attribute__((visibility("default")))`.

## Adding a source file

- Enabler: add it to `PURE_SRCS` or `RUNTIME_SRCS` in `components/enabler/Makefile`; nothing else lists sources.
- Overlay shim: every `*.c` and `*.m` is built; add it to `OBJC_TEST_SRCS` or `PURE_TEST_SRCS` in its Makefile when
  tests need it.
- Overlay loader: add the file to `SRCS` in its Makefile. Shared C code a component compiles in (`macho_rebind.c`,
  `gluon_log.c`) has a variable in `components/native.mk`.
- steam-shim: `gluon_bridge.exe` is built with MinGW; testable logic goes in plain C (`command_line.c`) so its tests
  run on the Mac.

## Checks before committing

- `make -C components/<name> test` for `enabler`, `overlay-shim`, `overlay-loader` and `steam-shim` (also run by CI and `smoke.sh`).
- `./scripts/lint.sh`: `clang-tidy` through each component's `make tidy` (function size limits in `.clang-tidy`;
  extract a named step instead of raising a limit) and `clang-format --dry-run` on every tracked `.c`, `.h`, `.m` under
  `components/`. Apply the format with the pinned binary in `build/lint-tools/bin/clang-format -i <files>`.
- A suppression (`NOLINT`) is local and carries its reason (ADR 0035, point 7).
