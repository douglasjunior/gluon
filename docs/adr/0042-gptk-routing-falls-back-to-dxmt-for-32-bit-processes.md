# 0042 — D3DMetal routing falls back to DXMT for 32-bit processes

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

D3DMetal comes from the user's Game Porting Toolkit (GPTK), which contains `x86_64-windows` DLLs only, and Wine's
builtin DLL search is per architecture: for each directory on `WINEDLLPATH` it looks in `<dir>/<arch>-windows`. A
32-bit process routed to D3DMetal finds no builtin i386 `d3d11`, `dxgi` or `winemetal`. Sniper Elite 4 (app 312660)
starts a 32-bit Rebellion launcher whose install also holds `SniperElite4_DX12.exe`, so D3D12 detection
([ADR 0012](0012-per-game-quirks-and-automatic-d3d12-detection.md)) set `GLUON_D3D11=d3dmetal`. Wine logged
`find_builtin_dll ... cannot find builtin library for ...\syswow64\d3d11.dll` and
`Initialization of L"winemetal.dll" failed`, and the launcher showed "requires the Platform Update for Windows Vista
(KB971512)".

D3D12 detection is per app, not per process: it scans the files of the game's install (names in the install folder, as
[ADR 0012](0012-per-game-quirks-and-automatic-d3d12-detection.md) describes; the result is cached per app id) and sets
one variable for the whole run. That is the multi-API case of [ADR 0048](0048-directx-fallback-for-multi-api-games.md):
Sniper Elite 4's launcher run gets `d3dmetal` for the DX11 game executable too, because a DX12 executable sits in the
same folder. Nothing in the launcher can know, before Wine starts a process, which of them it will be.

The first attempt read the PE architecture of the first program and made D3DMetal unavailable for the whole run when it
was 32-bit. That regressed Gotham Knights (app 1496790): a 32-bit EOS bootstrapper (`GothamKnights.exe`, PE32) starts
the 64-bit, D3D12-only game (`Mercury\Binaries\Win64\GothamKnights.exe`). Routing was decided once, from the first
program, so even an explicit `GLUON_D3D11=d3dmetal` fell back to DXMT, the game loaded DXMT's `dxgi` and `d3d11`, and
it reported "DX12 is not supported on your system".

## Considered Options

- Special-case the app id in `Quirks.table`.
- Make D3D12 detection skip 32-bit programs.
- Make backend availability depend on the architecture of the first program (the first attempt).
- Let the DLL search path decide per process: GPTK first, DXMT second.

## Decision Outcome

Chosen option: "GPTK first, DXMT second". The launcher cannot decide per process, but Wine does: when D3D10/11 is
routed to D3DMetal, `DllRouting.make` (`GraphicsBackends.swift`) puts `gptk/wine` before `lib/dxmt` on the DLL path.

- A 64-bit process resolves `d3d11` and `dxgi` from the GPTK.
- A 32-bit process finds no `i386-windows` directory under `gptk/wine` and resolves DXMT's `i386-windows` DLLs, which
  is what DXMT is for.

The routing is therefore per process, by the architecture of the process, and a bootstrapper's architecture no longer
restricts its children. The extra `d3d10core=b` and `winemetal=b` overrides are DXMT's i386 needs; `=b` only rules out
a native copy that is not installed in the prefix. No app id, architecture detection or backend availability rule is
involved. The reasoning and the check that the DLL names resolve this way live here and in the tests, not in the code
comment, which keeps only the why.

Proton has no equivalent: DXVK and vkd3d-proton ship both architectures.

### Is the 64-bit behaviour unchanged?

Not entirely, and this is not tested with a real GPTK. Before this decision a 64-bit D3DMetal run had only `gptk/wine`
on the path with `d3d11=b;dxgi=b`; Gluon's staging moves Wine's own `d3d10core` to `lib/wined3d`, so a 64-bit D3D10
title found `d3d10core` only if the GPTK had one. Now `lib/dxmt` is on the path of every D3DMetal run, so for a name the
GPTK lacks (`d3d10core.dll`, `winemetal.dll`; the repository holds no GPTK to list its files) a 64-bit process can
resolve DXMT's x86_64 copy, next to the GPTK's `dxgi`. For D3D11 and D3D12 titles, the 64-bit cases this PR was
written for, `d3d11` and `dxgi` come from the GPTK (first on the path) and nothing loads `d3d10core`. A D3D10-only
title routed to D3DMetal could pair DXMT's `d3d10core` with D3DMetal's `dxgi`; no such title was run. Whether it found
a `d3d10core` before depended on the GPTK's contents, which this repository cannot list, and a user can pick the
backend with `GLUON_D3D11`. The claim "unchanged" is therefore limited to what the unit tests assert: the path order, the overrides
and that no entry repeats.

### Consequences

- Good: the 32-bit launcher of a D3D12 title starts on DXMT and its 64-bit game gets D3DMetal.
- Good: no per-launch reading of executables.
- Bad: a 32-bit process that calls D3D12 finds no D3D12 implementation (the GPTK has no i386 `d3d12`).
- Bad: DXMT's 64-bit `d3d10core` and `winemetal` are reachable from a D3DMetal process (see above).
- Bad: the DX11 executable of a multi-API title that detection sent to D3DMetal runs on D3DMetal's D3D11, not on DXMT
  (the case of ADR 0048); the user can choose the lower path per game.
- Tested by `DllRoutingTuningTests` (the path and override lists) and by the smoke item "32-bit process under D3DMetal
  routing resolves DXMT's i386 DLLs", which uses a stand-in GPTK folder (no D3DMetal files) and a 32-bit sample.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md) ("Graphics backends"), [CONFIGURATION.md](../CONFIGURATION.md),
[ADR 0006](0006-graphics-backend-per-direct3d-api.md), [ADR 0032](0032-gptk-import-only-no-redistribution.md). The
file name says "gptk" because `.gitignore` and the `tracked-files` check of `scripts/lint.sh` reject a path that names
D3DMetal.
