# 0047 — Keep DXMT's placed memory out of Wine's executable pages

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

32-bit Direct3D 10/11 games freeze for about one second, again and again, under DXMT. BioShock (Steam 7670, D3D10 by
default) does it about once per second and its Bink intro videos stay black; with `-dx9` (wined3d) it is smooth. The
cause is documented in [3Shain/dxmt#161](https://github.com/3Shain/dxmt/issues/161) and measured in
[vitas13/dxmt-32bit-stall-workaround](https://github.com/vitas13/dxmt-32bit-stall-workaround):

- A 32-bit process cannot address the memory Metal allocates, so DXMT allocates the memory of its dynamic, staging and
  query buffers itself ("placed" memory: `wsi::aligned_malloc(length, 4096)` in `dxmt_buffer.cpp`, `dxmt_texture.cpp`,
  `dxmt_context.cpp` and `dxmt_occlusion_query.hpp`, and `malloc` for the blocks of the argument buffer and staging
  rings in `dxmt_ring_bump_allocator.hpp`) and wraps it with `newBufferWithBytesNoCopy`. The memory is at most 4 KB
  aligned and its length is not rounded, so it shares 16 KB host pages with other heap data.
- Wine maps every page of a process executable once any of its modules lacks `NX_COMPAT`
  (`dlls/ntdll/loader.c` sets `MEM_EXECUTE_OPTION_ENABLE`, then `virtual_set_force_exec` and `mprotect_exec` in
  `dlls/ntdll/unix/virtual.c` add `PROT_EXEC` to every `PROT_READ` mapping). Many 32-bit games and some of their DLLs
  lack the flag, and a game may load such a DLL after its buffers exist.
- Under Rosetta (4 KB pages on a 16 KB host), a fault on an executable 4 KB page inside a 16 KB page the GPU has used
  is retried about 100,000 times for about a second. The same pages mapped read-write never stall; pages touched before
  the buffer is created do not stall; a `fork()` arms the condition again.

DXMT v0.80 does not change this and upstream `main` still uses `aligned_malloc`.

## Considered Options

- **Pre-touch the pages** before each buffer is created, and again after `fork()`, as the published workaround does
  (from a library injected with `DYLD_INSERT_LIBRARIES` that replaces an entry in winemetal's call table).
- **winemetal drops the execute permission** (`mprotect`) of placed memory before Metal wraps it.
- **Turn DEP on** (set `NX_COMPAT` on the game or its DLLs, or stop forcing execute permission).
- **Wine: never force execute permission on graphics memory**, with DXMT allocating it as such, in host pages of its
  own.

## Decision Outcome

Chosen option: "Wine never forces execute permission on graphics memory, DXMT allocates placed memory as such", because
it removes the condition instead of working around its symptom, and each side does what it knows: DXMT knows what the
memory is for, Wine decides its permissions.

- `patches/dxmt/0003` (written to be sent upstream; `0001` and `0002` are build fixes for Gluon's toolchain): in a
  32-bit process `wsi::allocate_placed_memory` takes whole 16 KB host pages with `VirtualAlloc2` and
  `MEM_EXTENDED_PARAMETER_GRAPHICS`, the Windows attribute for memory shared with a graphics device, and returns the
  pointer with the rounded length the Metal buffer is created with. Every placed allocation goes through it, the blocks
  of the ring allocators too (they own their memory and free it the same way). Other processes keep the 4 KB aligned
  allocation.
- `patches/wine-cx/graphics-memory-never-executable.patch`, also in `patches/wine-upstream/`: a view allocated with that
  attribute is marked, and `virtual_set_force_exec`, `mprotect_exec` and the allocation path never add `PROT_EXEC` to
  it, however late a module without `NX_COMPAT` is loaded. An explicit `PAGE_EXECUTE_*` request is still honored.

The stall needs an executable page, so no executable page remains on memory the GPU uses, and nothing has to be redone
after `fork()`.

Why not the others:

- **Pre-touching** keeps the 4 KB sharing and the executable pages, so it depends on timing (pages written before the
  GPU first uses the buffer, again after every `fork()`) and needs a library injected into Wine's loader and a table
  index valid for one exact `winemetal.so` build. It is a diagnosis tool, not a design.
- **`mprotect` in winemetal** guesses from the pointer and length whether the memory is dedicated to the buffer, and
  the permission it removes is added back by Wine's next `virtual_set_force_exec` (a module without `NX_COMPAT` loaded
  late). It repairs the permission after the fact instead of keeping it.
- **DEP on** is not a fix: BioShock crashes with an execute fault when `NX_COMPAT` is set (tested); the game needs the
  execute permission Wine grants programs without the flag, so only DXMT's own memory can lose it.

### Evidence

Two samples time the placed memory directly. `d3d11_placed_memory_test32` and `d3d11_placed_memory_late_test32` (smoke
items "DXMT placed memory in a 32-bit process" and "... after a module without NX_COMPAT loads late") create 64 dynamic
buffers of 1 MB, let the GPU read each, and time the first CPU store into it; the late one loads a DLL without
`NX_COMPAT` after the buffers were used. The verdict is the CPU time of the slowest store against 250 ms (a stall is
about 1100 to 1300 ms; where the memory starts is only printed). `d3d11_argument_buffer_test32` (smoke item "DXMT
argument buffer ring in a 32-bit process") covers the ring allocators: after one untimed warm-up frame, 12 frames of
20,000 draws that change the vertex buffers and the shader resource each time, so DXMT's encoder thread fills new
argument buffer blocks while the GPU reads them. The encoder runs on its own thread, so the stall is wait time, not CPU
time of the caller: the verdict is the slowest frame, including the wait for the GPU, against 250 ms.

Slowest result in ms on one machine, one run each, for DXMT v0.80 as it is and with `patches/dxmt/0003`, with Wine built
without and with `graphics-memory-never-executable.patch` (`ntdll.so` swapped, nothing else changed):

| DXMT | Wine | `d3d11_placed_memory_test32` | `d3d11_placed_memory_late_test32` | `d3d11_argument_buffer_test32` |
|---|---|---|---|---|
| v0.80 | without the patch | 1300, FAIL | 1130, FAIL | not run |
| v0.80 | with the patch | 1310, FAIL | 1120, FAIL | not run |
| with `0003` | without the patch | 1300, FAIL | 1130, FAIL | not run |
| with `0003` | with the patch | 10, PASS | 10, PASS | 57, PASS |

So neither side is enough alone: host pages of DXMT's own do not help while Wine makes them executable, and Wine's
exemption does not help memory that is not marked as graphics memory. Both Wine variants carry the Wine patch
(`patches/wine-cx/` and `patches/wine-upstream/`; it applies to `wine-11.0` with `--fuzz=0` and `virtual.c` compiles).

Through Steam, BioShock's D3D10 mode with `0003`, the ring allocator blocks and Wine's patch runs without the
once-per-second freezes in the menu and in gameplay. The freezes were writes into the argument buffer ring on DXMT's
encoder thread (timed there).

### Consequences

- Good: no stall by construction, in `fork` cases and after a late module load too, with no injected library or
  build-specific table index.
- Good: a small series that fits DXMT's own structure and can go upstream; placed memory of 32-bit processes no longer
  shares pages with the heap, so DXMT cannot corrupt neighbours and neighbours cannot stall DXMT.
- Bad: every 32-bit placed allocation takes 64 KB of address space (the allocation granularity; 4 KB before, and
  16 KB of it committed). A game with thousands of small dynamic buffers spends a visible part of its 2 to 4 GB
  address space; pooling small buffers inside DXMT's existing suballocation is the way out if one does.
- Bad: Gluon carries a small Wine patch (`virtual.c`, one view flag) in both variants until Wine or DXMT make the
  patch unnecessary.
- Bad: Gluon builds DXMT from source: it pins the DXMT submodule and the LLVM 15.0.7 source, needs `meson` and Apple's
  Metal Toolchain, and a first build compiles LLVM (cached by a stamp, see below).

### Building DXMT from source

The prebuilt DXMT v0.80 release cannot take a patch. Gluon pins DXMT as a git submodule (`third_party/dxmt`), like
Dobby: a source tree is a git dependency ([0020](0020-pin-dependencies-with-submodules-and-sbom.md)), a clone keeps
DXMT's own `include/native/directx` submodule intact, which its build checks for, and Dependabot can bump it. v0.81
does not change the stall, so there is no reason to take a new DXMT in the same change.

DXMT links LLVM 15 exactly, as static libraries, and Homebrew has no x86_64 build of that major version.
`scripts/build-llvm.sh` builds the pinned `llvm-project` archive with DXMT's own configuration (x86_64, no targets, no
tools); `scripts/build-dxmt.sh` copies the submodule tree, applies `patches/dxmt/` and builds the 64-bit and 32-bit PE
DLLs and `winemetal.so` against the Wine installed in the dist; `scripts/stage-graphics.sh` stages the result in the
layout of DXMT's release archive (`lib/dxmt/`). Both scripts rebuild only when their stamp changes
(`scripts/lib/build-prefix.sh`); CI keys its LLVM cache on `build-llvm.sh --stamp`.

## More Information

- [dxmt#161](https://github.com/3Shain/dxmt/issues/161), the workaround repository (reproduction without Wine in
  `repro/stall.m`); Wine `dlls/ntdll/loader.c` (`NX_COMPAT` check), `dlls/ntdll/unix/virtual.c`.
- Builds on [0006](0006-graphics-backend-per-direct3d-api.md) and
  [0020](0020-pin-dependencies-with-submodules-and-sbom.md).
