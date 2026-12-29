# BioShock (and Batman: Arkham Origins)

What was measured while debugging BioShock (Steam 7670), and the Batman: Arkham Origins (Steam 209000) facts tied to it.

Sections: stall under stock DXMT, freeze and deadlock on `arm64`, D3D10 and D3D9 fixes, open items, SteamStub.

## Stall under stock DXMT

32-bit D3D10/11 games stall for about a second under stock DXMT on `cx` (BioShock, Steam 7670: a freeze about once per
second and black Bink videos; fine with `-dx9`). The tree carries the fix described in
[0047](../../../../docs/adr/0047-keep-dxmt-placed-memory-out-of-wines-executable-pages.md). On `cx` the smoke items
"DXMT placed memory in a 32-bit process", "... after a module without NX_COMPAT loads late" and "DXMT argument buffer
ring in a 32-bit process" prove it; on `arm64` they pass with and without the fix, because the stall does not appear
there. The items "DXMT small placed buffers share host pages in a 32-bit process", "DXMT placed memory of random sizes
..." and "DXMT places small buffers in a fragmented address space ..." check the allocator on both variants. The final
code (DXMT v0.81, the slab allocator with its fallback, and the Wine patch) was validated through Steam on `cx` (Apple
M5, macOS 27.2, Metal HUD on): BioShock in D3D10 holds a flat 60 fps in gameplay, the HUD shows DXMT v0.81, and there is
no stall. Its audio crackles, a separate issue that was there before the placed-memory fix. Batman: Arkham Origins
(Steam 209000, D3D11) was run through Steam with the allocator before its last changes: it plays the intro videos,
reaches the title screen at about 56 fps and gameplay at about 91 fps (1280x832), with a few slower frames while loading
and no one-second freeze; it was not run again with the final code.

## Freeze and deadlock on `arm64`

On `arm64` BioShock in D3D10 still freezes for seconds when the player moves, with 7 to 12 threads spinning at 100%
(most at DXMT's real-time worker priority), and can deadlock on a critical section (`RtlpWaitForCriticalSection ...
blocked by`); this is not the placed-memory stall and its cause is not known. Lowering DXMT's worker priority did not
change it. Wine reported no ID registers on macOS, so FEX emulated every x86 locked instruction with load/store
exclusive loops; `ntdll-unix-macos-id-registers.patch` reports them
([0061](../../../../docs/adr/0061-report-arm64-id-registers-on-macos.md)), which raised a contended 4-thread spin lock
from 0.3M to 3.2M acquisitions/s, but BioShock through Steam with the patch (registers confirmed in its prefix) froze
and deadlocked as before, and so did runs with `FEX_SMCCHECKS=none` and with `FEX_MULTIBLOCK=0`; hardware TSO keeps x86
store order across threads (a message-passing test saw no violation). FEX invalidating translated code when memory
protections change ([FEX-Emu/FEX#6107](https://github.com/FEX-Emu/FEX/issues/6107)) is not the cause either: a counting
build spent 0.2 s invalidating and 0.1 s waiting for it over a whole frozen session. The game suspends each of its
threads once, right after creating it, and never during play, so a thread suspended while holding a FEX lock
([FEX-Emu/FEX#6216](https://github.com/FEX-Emu/FEX/issues/6216)) is not it. The deadlock is always the last two threads
the game creates. A wake-up that never arrives may be the cause: in a 32-bit process on `arm64`, a thread waiting for an
SRW lock sometimes sleeps for good although the lock is free. A 16-waiter condition variable sample left a waiter
blocked in 4 of 40 runs with the ID register patch and 2 of 30 without it, and never on `cx` (20 runs), natively on
arm64 or as x86-64 code (30 runs each). A copy of Wine's lock and wait-on-address code inside the sample shows the
blocked thread was taken off the wait queue and sent its alert, and never woke. Handing an alert that comes for another
wait back to the thread, in `RtlWaitOnAddress`, did not stop it. The smoke item "a condition variable wakes its waiters
at the host's rate (32-bit)" reports such a waiter without failing. BioShock on `arm64` is parked with its cause
unknown. Batman: Arkham Origins was not run on `arm64`.

## D3D10 and D3D9 fixes

BioShock (Steam 7670) runs in D3D10 and, with the lower DirectX option
([0048](../../../../docs/adr/0048-directx-fallback-for-multi-api-games.md)), in D3D9: both reach the level and pass the
water-surface scene. Its D3D10 mode compiles plain HLSL at run time through `d3dx10_33`, and needs three groups of
fixes, each with a smoke item:

- Wine's shader compiler: `vkd3d-hlsl-sm4-half`, `vkd3d-hlsl-sample-cmp-offset`,
  `vkd3d-hlsl-unroll-one-loop-at-a-time`, `vkd3d-sv-clip-distance` and `d3dcompiler-d3d10-reflection` in
  `patches/wine-cx/`, plus `vkd3d-hlsl-sample-cmp-offset` in `patches/wine-arm64/` (the other four are already in
  Wine 12.0-rc2). Without them the game crashed with a NULL read after the intro videos, with every backend, or hung
  at the level load. Validated through Steam on `cx`: New Game loads the level in D3D10.
- DXMT's placed memory ("Stall under stock DXMT" above).
- DXMT draws without a vertex shader: `patches/dxmt/0002` drops them, as Direct3D does. Validated through Steam on
  `cx`: the water-surface scene no longer crashes in D3D10.

## Open items

Seen in Steam runs, cause not proven:

- **A manual save in D3D10 takes a long time** but completes. The log shows repeated
  `RtlpWaitForCriticalSection ... wait timed out ... blocked by <thread>` while one game thread sits at about 99 %
  CPU; lock contention is suspected, not proven. A save in D3D9 was not tested.
- **Sound effects crackle lightly** in D3D10 and D3D9 (music in the menu is fine). Ruled out: Wine's dsound math (an
  x87 build of dsound also crackles), 48 kHz resampling (it also crackles at 44.1 kHz) and CoreAudio underruns (no
  overload messages). The cause is unknown.
- **Not validated:** long play sessions, Steam Cloud, shadow shaders that sample with `tex2DOffset` on a generic
  `sampler`, which still fail to compile (`E5005`, as in upstream), so shadows may be missing, and BioShock / Batman
  on `arm64`.

## SteamStub games (BioShock): "Application load error (0x02)"

BioShock (app 7670, 32-bit, `.bind` section) exits before it loads any Steam client DLL. The trace
(`WINEDEBUG=+file,+reg,+loaddll`) shows it opening `Steam.dll` in its own folder and every parent up to `Z:\`, never
reading the registry. macOS Steam has no `legacycompat` files, so Gluon fetches Valve's from Valve's CDN and the
launcher places `Steam.dll` at the root of the game's Steam library, an ancestor of the game folder
([0039](../../../../docs/adr/0039-valve-legacycompat-files-fetched-from-valve.md)). Validated on BioShock: the file
inside the prefix, as Proton has it, did not help, and the same file in a folder above the game (or next to the exe)
lets the game start.
