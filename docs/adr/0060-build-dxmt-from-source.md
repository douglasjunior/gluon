# 0060 — Build DXMT from source

- Status: Accepted
- Date: 2026-12-18

## Context and Problem Statement

Gluon used DXMT's prebuilt release archive: its `winemetal.so` set the macOS floor
([0035](0035-steam-build-data-and-repository-checks.md), point 7) and nothing in it could change. A fix inside DXMT
cannot be applied to a prebuilt binary, and [0047](0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md)
needs one (`patches/dxmt`). DXMT also links LLVM 15 exactly, as static libraries, and Homebrew has no package of that
major version for both Mac architectures.

## Considered Options

- **Keep the prebuilt release** and work around DXMT from outside (an injected library, a binary patch).
- **Fork DXMT** into a repository of our own.
- **Pin DXMT's source as a submodule, apply `patches/dxmt` at build time, and build LLVM 15 from its pinned source.**

## Decision Outcome

Chosen option: "pin the source and patch it at build time", because it is the only one that changes DXMT's code
without a fork to maintain: a patch is a reviewable diff that can go upstream, and a release bump moves the gitlink.

- `third_party/dxmt` is a git submodule at the release commit (the SBOM's `gluon:tag` only names the release), like
  Dobby: a source tree is a git dependency ([0020](0020-pin-dependencies-with-submodules-and-sbom.md)), a clone keeps
  DXMT's own `include/native/directx` submodule, which its build checks for, and Dependabot can bump it. DXMT is
  LGPL-2.1-or-later (CodeWeavers), so its libraries stay separate and replaceable in the runtime, and the modified
  source is that commit with `patches/dxmt/` ([LICENSES.md](../LICENSES.md)).
- `scripts/build-dxmt.sh` copies the tree without git metadata, gives the copy a one-commit repository tagged with the
  pinned release (DXMT labels its build with `git describe`, which the Metal HUD and the log show), applies the patches
  with `patch --fuzz=0`, and builds the 64-bit (x86_64 for `cx`, ARM64EC for `arm64`) and 32-bit PE DLLs and
  `winemetal.so` with meson against the Wine installed in the variant's dist. `scripts/stage-graphics.sh` stages the
  result in the layout of DXMT's release archive (`lib/dxmt/`).
- `scripts/build-llvm.sh` builds the pinned `llvm-project` archive with DXMT's own configuration for the variant's Mac
  architecture (no targets, no tools) into `build/llvm-<arch>`.
- Both scripts rebuild only when their stamp changes, and take the result of another worktree with the same stamp
  instead (`stamp_matches` and `reuse_from_worktree` in `scripts/lib/common.sh`). `build-dxmt.sh` runs `build-llvm.sh`
  only when its own stage is not current. CI caches the directory `build-llvm.sh --prefix` names under the key
  `build-llvm.sh --stamp` prints, and saves it even when a later step fails.
- The macOS floor is the deployment target Gluon builds DXMT for (`min_macos`), not the one of a downloaded binary
  (amends point 7 of 0035; the value itself is unchanged).

### Consequences

- Good: Gluon can fix DXMT, and a fix is a patch that can be sent upstream and dropped when upstream has it.
- Good: DXMT is built for Gluon's own deployment target and Wine, and its source is the modified source the LGPL asks
  for.
- Bad: a build needs `meson`, `ninja`, Apple's Metal Toolchain (DXMT compiles Metal shaders) and, the first time, an
  LLVM build, the longest step of a first build ([BUILDING.md](../BUILDING.md)).
- Bad: every DXMT release bump rebases the patches ([patches/dxmt/README.md](../../patches/dxmt/README.md)).

## More Information

- Builds on [0020](0020-pin-dependencies-with-submodules-and-sbom.md) and
  [0052](0052-reuse-builds-across-worktrees.md); amends [0035](0035-steam-build-data-and-repository-checks.md).
- The first patch, and why it exists: [0047](0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md).
