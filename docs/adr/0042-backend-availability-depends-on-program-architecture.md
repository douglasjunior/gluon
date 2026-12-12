# 0042 — Backend availability depends on the program's architecture

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

Gluon decides which backends can run from what the installation provides (variant, GPTK, Vulkan drivers), never from
the program being launched. D3DMetal comes from the user's GPTK, which contains `x86_64-windows` DLLs only. A 32-bit
program cannot load them, and Wine finds no builtin i386 `d3d11`, `dxgi` or `winemetal` either. Sniper Elite 4 (app
312660) launches a 32-bit Rebellion launcher whose install also holds `SniperElite4_DX12.exe`, so D3D12 detection
([ADR 0012](0012-per-game-quirks-and-automatic-d3d12-detection.md)) set `GLUON_D3D11=d3dmetal` and the launcher stopped
with a "Platform Update for Windows Vista (KB971512)" error. DXMT ships both architectures and runs 32-bit D3D11 titles.

## Considered Options

- Special-case the app id in `Quirks.table`.
- Make D3D12 detection skip 32-bit programs.
- Make backend availability a function of the program's architecture, read once from its PE header.

## Decision Outcome

Chosen option: "backend availability depends on the program's architecture". Detection says what a title wants;
`BackendSelection` decides what can run. `ProgramArchitecture` (the single owner of the fact) reads the PE machine type
of the program being launched, and `BackendSelection.Capabilities.program` makes D3DMetal unavailable for a 32-bit
program ("D3DMetal has no 32-bit support"). The existing fallback order and notices apply: D3D10/11 uses `dxmt`, D3D12
uses `vkd3d`, then `wined3d`. A program whose header cannot be read or has another machine type restricts nothing, so
64-bit programs behave as before. No app id is involved, and detection and quirks are unchanged.

Proton has no equivalent problem: DXVK and vkd3d-proton ship both architectures, so its backends do not depend on the
program's bitness.

### Consequences

- Good: a 32-bit launcher of a D3D12 title gets DXMT and starts; the same rule covers any 32-bit title that requests
  D3DMetal; `GLUON_RESOLVED` and the dry-run report show the backends actually used.
- Bad: a 32-bit program now prints a D3D12 fallback notice even though it never calls D3D12.
- Bad: backends are chosen once for the launched program. A 64-bit D3D12 child process started by a 32-bit launcher
  inherits the launcher's routing (DXMT, vkd3d or wined3d for D3D12) instead of D3DMetal.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md) ("Graphics backends"), [CONFIGURATION.md](../CONFIGURATION.md),
[ADR 0006](0006-graphics-backend-per-direct3d-api.md), [ADR 0032](0032-gptk-import-only-no-redistribution.md).
