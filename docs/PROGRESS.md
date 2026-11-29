# Progress

## Current state
Active milestone: M0 done (docs), M1 not started. Reference sources cloned into `third_party/` (gitignored). DXMT v0.80 release downloaded to `build/dl/`. Nothing builds yet.

## Next step
Waiting for the user to approve host tool installation (see `docs/STATUS.md` "User actions"). Then: install `cmake`/`meson` if approved, build Wine 11.0 for x86_64 under Rosetta into `dist/gluon/` via `scripts/build.sh` (see `docs/ARCHITECTURE.md`).

## Open decisions / blockers
- Permission to install/keep Homebrew build tools.
- Full Xcode (Metal toolchain) is not installed; only needed to build DXMT/KosmicKrisp from source.

## Log
- 2026-11-29 — Antigravity — M0: architecture, licenses, agent files, deps.lock, gitignore, license choice (GPL-3.0-or-later). Commit: see next entry once recorded.
