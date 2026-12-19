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

DXMT v0.81, the version Gluon builds ([0060](0060-build-dxmt-from-source.md)), does not change this, and upstream
`main` still uses `aligned_malloc`.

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
  take a run of host pages in 1 MB slabs that only placed memory uses; larger ones take a region each, and so does a
  small one when the address space has no free range left for a slab. Freed runs are
  reused, and an empty slab is released unless it is the only empty one. When `VirtualAlloc2` fails the function throws
  DXMT's `MTLD3DError`, as DXMT does when it cannot create a thread, so a Metal buffer never wraps a null pointer: a
  resource creation that needed the memory fails with `E_FAIL` and the error in the log, and an allocation where DXMT
  has no error path (a `Map` with `D3D11_MAP_WRITE_DISCARD`, a new ring block on the encoder thread) ends the process
  there with the error, not at a later access. Every placed allocation goes through it, the blocks of the ring
  allocators too (they own their memory and free it the same way). Other processes behave as DXMT v0.81 does: buffers
  and the dummy constant buffer keep their 4 KB aligned allocation, and the ring blocks keep `malloc` and `free`. The
  one difference is that these allocations, too, throw `MTLD3DError` when they return null, where v0.81 passed the null
  pointer on.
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
18 KB (one host page and DXMT's own objects) and the address space falls back to within 3 MB of where it was. DXMT
v0.81 costs 14 KB per buffer, in heap memory that is not host-page aligned and that the heap keeps after the buffers
are released.

On `arm64` the synthetic stall does not appear: x86 code runs in FEX inside a native arm64 Wine, not under Rosetta, so
no executable 4 KB page is emulated inside a 16 KB host page the GPU uses. With Wine 12.0-rc2 without the Wine patch,
the same samples give 10, 10 and 12 ms (PASS) with DXMT v0.81 as it is (its buffers 4 KB aligned in the heap, in pages
Wine made executable) and 10, 10 and 12 ms with `0001`. So `patches/wine-arm64/` does not carry the Wine patch;
`0001` is built for `arm64` too, where it keeps 32-bit placed memory in host pages of its own (18 KB per 4 KB buffer in
`d3d11_small_placed_memory_test32`, as on `cx`) and returns it. BioShock in D3D10 on `arm64` reaches gameplay but
freezes while shaders compile; that is a separate open investigation (FEX invalidating translated code when memory
protections change, [FEX-Emu/FEX#6107](https://github.com/FEX-Emu/FEX/issues/6107)), not shown to be the placed-memory
stall, which the synthetic samples do not reproduce there.

Through Steam on `cx`, BioShock's D3D10 mode with `0001` and Wine's patch holds a flat 60 fps in gameplay, with the
Metal HUD showing DXMT v0.81 and no stall. The freezes it had were writes into the argument buffer ring on DXMT's
encoder thread (timed there).

`d3d11_placed_memory_stress_test32` (smoke item "DXMT placed memory of random sizes keeps its contents and goes back in
a 32-bit process") checks the bookkeeping of the slabs: 1500 creations and releases of dynamic buffers of pseudo-random
sizes (fixed seed, 1 byte to 17 host pages) in an order that frees runs out of sequence and reuses them. Each buffer is
filled with a pattern and read back later, its memory must start on a host page and share none with another live buffer,
and the address space must return to within 4 MB of where it was. `d3d11_placed_memory_fragmented_test32` (smoke item
"DXMT places small buffers in a fragmented address space of a 32-bit process") reserves the address space in 64 KB
granules and releases every other one, so no 1 MB range is free, and creates 256 buffers of 4 to 36 KB, all of which
must succeed with the same checks.

Each new sample fails without what it checks (`cx`, Apple M5, one run each, DXMT built for the test alone). Against
stock DXMT v0.81 the random-size sample reports 1057 problems (memory not on a host page, shared pages) and the address
space does not go back. Without the fallback to a region of its own, the fragmented sample creates 36 buffers and fails
the other 220 (`Failed to allocate 1048576 bytes of placed memory (VirtualAlloc2 error 8)`). It also counts the free
granules before and after, to catch regions that are not freed. `d3d11_no_vertex_shader_test32`, the sample of
`patches/dxmt/0002`, crashes with a null read in `d3d11.dll` on the first draw without a vertex shader when DXMT is
built with `0001` and without `0002`, and passes with it.

### Consequences

- Good: no stall by construction, in `fork` cases and after a late module load too, with no injected library or
  build-specific table index.
- Good: a small series that fits DXMT's own structure and can go upstream; placed memory of 32-bit processes no longer
  shares pages with the heap, so DXMT cannot corrupt neighbours and neighbours cannot stall DXMT.
- Good: a 32-bit process runs out of address space no sooner than with DXMT as it is, give or take a host page per
  allocation: small allocations share 1 MB slabs, so a 4 KB buffer costs one 16 KB host page, and only allocations
  over 256 KB take a region (at most one 64 KB granule of padding each). Running out fails where the memory is
  allocated, never as a null buffer used later. 64-bit processes now fail the same way (`MTLD3DError`) where v0.81
  used a null pointer.
- Bad: placed memory is rounded up to 16 KB, so the smallest allocation, the 4 KB page that DXMT gives a small dynamic
  buffer for its renamed copies (`SuballocateFromOnePage`), commits four times the memory it did. The slab DXMT keeps
  empty and the free runs inside used slabs stay committed, as freed heap memory does.
- Bad: when the address space is too fragmented for a slab, each small allocation takes a region of its own, which
  costs a 64 KB allocation granule however small the allocation is, and every allocation retries the slab search
  (under the heap's lock) until a 1 MB range is free again.
- Bad: Gluon carries a small Wine patch (`virtual.c`, one view flag) in the `cx` variant until Wine or DXMT make the
  patch unnecessary.

## More Information

- [dxmt#161](https://github.com/3Shain/dxmt/issues/161), the workaround repository (reproduction without Wine in
  `repro/stall.m`); Wine `dlls/ntdll/loader.c` (`NX_COMPAT` check), `dlls/ntdll/unix/virtual.c`.
- Builds on [0006](0006-graphics-backend-per-direct3d-api.md) and
  [0020](0020-pin-dependencies-with-submodules-and-sbom.md).
