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

DXMT v0.81, the version Gluon builds, does not change this, and upstream `main` still uses `aligned_malloc`.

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

- `patches/dxmt/0001` (written to be sent upstream): in a 32-bit process `wsi::allocate_placed_memory` returns whole
  16 KB host pages (16 KB is the largest host page of a Mac: Apple silicon's, which holds four of Rosetta's 4 KB pages)
  from regions taken with `VirtualAlloc2` and `MEM_EXTENDED_PARAMETER_GRAPHICS`, the Windows attribute for memory
  shared with a graphics device, with the rounded length the Metal buffer is created with. Allocations of up to 256 KB
  take a run of host pages in 1 MB slabs that only placed memory uses; larger ones take a region each. Freed runs are
  reused, and an empty slab is released unless it is the only empty one. When `VirtualAlloc2` fails the function throws
  DXMT's `MTLD3DError`, as DXMT does when it cannot create a thread, so a Metal buffer never wraps a null pointer: a
  resource creation that needed the memory fails with `E_FAIL` and the error in the log, and an allocation where DXMT
  has no error path (a `Map` with `D3D11_MAP_WRITE_DISCARD`, a new ring block on the encoder thread) ends the process
  there with the error, not at a later access. Every placed allocation goes through it, the blocks of the ring
  allocators too (they own their memory and free it the same way). Other processes keep the 4 KB aligned allocation.
- `patches/wine-cx/graphics-memory-never-executable.patch`: a view allocated with that attribute is marked, and
  `virtual_set_force_exec`, `mprotect_exec` and the allocation path never add `PROT_EXEC` to it, however late a module
  without `NX_COMPAT` is loaded. An explicit `PAGE_EXECUTE_*` request is still honored. The `cx` variant carries it;
  `arm64` does not carry it: the synthetic samples pass without it, and the game result is open (Evidence).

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

Slowest result in ms on one machine (Apple M5, `cx`), one run each, for DXMT v0.81 as it is and with
`patches/dxmt/0001`, with Wine built without and with `graphics-memory-never-executable.patch` (`ntdll.so` swapped,
nothing else changed):

| DXMT | Wine | `d3d11_placed_memory_test32` | `d3d11_placed_memory_late_test32` | `d3d11_argument_buffer_test32` |
|---|---|---|---|---|
| v0.81 | without the patch | 1290, FAIL | 1260, FAIL | 1262, FAIL |
| v0.81 | with the patch | 1300, FAIL | 1270, FAIL | 1263, FAIL |
| with `0001` | without the patch | 1300, FAIL | 1090, FAIL | 1264, FAIL |
| with `0001` | with the patch | 10, PASS | 0, PASS | 20, PASS |

So neither side is enough alone: host pages of DXMT's own do not help while Wine makes them executable, and Wine's
exemption does not help memory that is not marked as graphics memory.

`d3d11_small_placed_memory_test32` (smoke item "DXMT small placed buffers share host pages in a 32-bit process")
measures the address space of placed memory: it creates 1024 dynamic buffers of 4 KB and counts the 64 KB allocation
granules the process holds before, with them, and after releasing them. With `0001` and Wine's patch each buffer costs
18 KB (one host page and DXMT's own objects) and the address space falls back to within 3 MB of where it was. A region
per allocation, without the slabs, cost 66 KB per buffer; DXMT v0.81 as it is costs 14 KB, in heap memory that is not
host-page aligned and that the heap keeps after the buffers are released.

On `arm64` the synthetic stall does not appear: x86 code runs in FEX inside a native arm64 Wine, not under Rosetta, so
no executable 4 KB page is emulated inside a 16 KB host page the GPU uses. With Wine 12.0-rc2 without the Wine patch,
the same samples give 10, 10 and 12 ms (PASS) with DXMT v0.81 as it is (its buffers 4 KB aligned in the heap, in pages
Wine made executable) and 10, 10 and 12 ms with `0001`. So `patches/wine-arm64/` does not carry the Wine patch for now;
`0001` is built for `arm64` too, where it keeps 32-bit placed memory in host pages of its own (18 KB per 4 KB buffer in
`d3d11_small_placed_memory_test32`, as on `cx`) and returns it. This rests on synthetic samples only: BioShock in D3D10
on `arm64` reaches gameplay, but the owner reports freezes about every 20-30 s that are not measured yet, so whether
`arm64` needs the Wine patch is open until the Metal HUD log of a game run says what they are.

Through Steam on `cx`, BioShock's D3D10 mode with the placed memory fix (one region per allocation then, before the
slabs), the ring allocator blocks and Wine's patch ran without the once-per-second freezes in the menu and in gameplay.
The freezes were writes into the argument buffer ring on DXMT's encoder thread (timed there).

### Consequences

- Good: no stall by construction, in `fork` cases and after a late module load too, with no injected library or
  build-specific table index.
- Good: a small series that fits DXMT's own structure and can go upstream; placed memory of 32-bit processes no longer
  shares pages with the heap, so DXMT cannot corrupt neighbours and neighbours cannot stall DXMT.
- Good: a 32-bit process runs out of address space no sooner than with DXMT as it is, give or take a host page per
  allocation: small allocations share 1 MB slabs, so a 4 KB buffer costs one 16 KB host page, and only allocations
  over 256 KB take a region (at most one 64 KB granule of padding each). Running out fails where the memory is
  allocated, never as a null buffer used later.
- Bad: placed memory is rounded up to 16 KB, so the smallest allocation, the 4 KB page that DXMT gives a small dynamic
  buffer for its renamed copies (`SuballocateFromOnePage`), commits four times the memory it did. The slab DXMT keeps
  empty and the free runs inside used slabs stay committed, as freed heap memory does.
- Bad: Gluon carries a small Wine patch (`virtual.c`, one view flag) in the `cx` variant until Wine or DXMT make the
  patch unnecessary.
- Bad: Gluon builds DXMT from source: it pins the DXMT submodule and the LLVM 15.0.7 source, needs `meson` and Apple's
  Metal Toolchain, and a first build compiles LLVM (cached by a stamp, see below).

### Building DXMT from source

A prebuilt DXMT release cannot take a patch. Gluon pins DXMT v0.81 as a git submodule (`third_party/dxmt`), like
Dobby: a source tree is a git dependency ([0020](0020-pin-dependencies-with-submodules-and-sbom.md)), a clone keeps
DXMT's own `include/native/directx` submodule intact, which its build checks for, and Dependabot can bump it. The
commit is the pin; the SBOM's `gluon:tag` only names the release. DXMT v0.81 is LGPL-2.1-or-later (CodeWeavers), so
its libraries stay separate and replaceable in the runtime, and the modified source is that commit with
`patches/dxmt/`.

DXMT links LLVM 15 exactly, as static libraries (Apache-2.0 WITH LLVM-exception, compatible with the LGPL), and
Homebrew has no build of that major version for both Mac architectures. `scripts/build-llvm.sh` builds the pinned
`llvm-project` archive with DXMT's own configuration for the variant's Mac architecture (x86_64 for `cx`, arm64 for
`arm64`; no targets, no tools) into `build/llvm-<arch>`; `scripts/build-dxmt.sh` copies the submodule tree, applies
`patches/dxmt/` and builds the 64-bit (x86_64 for `cx`, ARM64EC for `arm64`) and 32-bit PE DLLs and `winemetal.so`
against the Wine installed in the variant's dist; `scripts/stage-graphics.sh` stages the result in the layout of
DXMT's release archive (`lib/dxmt/`). Both scripts rebuild only when their stamp changes, and take the result of
another worktree with the same stamp instead (`stamp_matches` and `reuse_from_worktree` in `scripts/lib/common.sh`);
CI caches the directory `build-llvm.sh --prefix` names under the key `build-llvm.sh --stamp` prints.

## More Information

- [dxmt#161](https://github.com/3Shain/dxmt/issues/161), the workaround repository (reproduction without Wine in
  `repro/stall.m`); Wine `dlls/ntdll/loader.c` (`NX_COMPAT` check), `dlls/ntdll/unix/virtual.c`.
- Builds on [0006](0006-graphics-backend-per-direct3d-api.md) and
  [0020](0020-pin-dependencies-with-submodules-and-sbom.md).
