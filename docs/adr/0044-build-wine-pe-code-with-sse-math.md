# 0044 — Build Wine's Windows code with SSE math

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

Wine's Windows (PE) code is compiled by mingw-w64. Its i686 target defaults to x87 floating point, and Rosetta 2
translates x87 far more slowly than SSE. In Brothers - A Tale of Two Sons (32-bit), FAudio's mixer inside the 32-bit
`xaudio2_7.dll` took about 20 ms to mix each 10 ms of audio, so the WASAPI buffer ran dry and the music crackled. A
counter in `winecoreaudio` showed about a third of CoreAudio's render callbacks finding the buffer short; a larger
buffer did not help, and a WASAPI test tone in the same Wine played clean.

## Considered Options

- Build all PE code with Proton's flags: `-march=nocona -mtune=core-avx2 -mfpmath=sse`, plus `-mstackrealign` on i386.
- Raise only FAudio's flags.
- Enlarge the audio buffers in `winecoreaudio` or FAudio.

## Decision Outcome

Chosen option: "Build all PE code with Proton's flags", because the cost is the x87 code itself, which every 32-bit
Wine DLL with float math shares (wined3d, the audio stack, D3DX). Proton builds its Wine with these flags
(`Makefile.in`, `i386_CFLAGS` and `x86_64_CFLAGS`). With them FAudio mixes the same 10 ms in about 0.16 ms in the same
game, and the crackle is gone. Bigger buffers only delay an underrun when the producer is slower than real time.

### Consequences

- Good: 32-bit Windows code no longer pays Rosetta's x87 cost; the same flags as Proton, so its fixes apply as tested.
- Good: the smoke item "32-bit Windows code uses SSE math" fails on a build without them.
- Bad: the PE code needs SSE3 (`nocona`), which every Mac that runs Rosetta has.
- Bad: changing the flags changes the Wine build stamp, so the next build compiles Wine from a fresh tree.

## More Information

- Flags: `PE_CFLAGS_I386` and `PE_CFLAGS_X86_64` in `scripts/build.sh`, passed to Wine's `configure`.
- Check: `check_pe_sse_math` in `scripts/smoke.sh`.
- Proton: `Makefile.in` in Valve's Proton repository.
