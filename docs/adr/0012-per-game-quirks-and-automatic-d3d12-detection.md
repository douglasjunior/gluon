# 0012 — Per-game quirks in code and automatic D3D12 detection

- Status: Amended by [0041](0041-d3d12-from-the-game-command-line.md)
- Date: 2026-11-29

## Context and Problem Statement

Some games need a specific fix. The Witcher 3 (292030): its REDlauncher crashes under Wine, and DXMT's `dxgi.dll` next to
GPTK's `d3d12.dll` makes `D3D12CreateDevice` jump to a NULL unix pointer. Hogwarts Legacy (990080) hit the same DLL
clash. Users should not have to know which games need which environment.

## Considered Options

- Document launch options per game and let users apply them.
- Proton-style per-app fixes keyed by Steam app id, in code.
- Detect D3D12 titles automatically.

## Decision Outcome

Chosen option: "Per-app quirks in code plus automatic D3D12 detection". `Quirks.table`
(`components/launcher/Sources/GluonKit/Quirks.swift`) maps a Steam app id to environment defaults (an exported variable
wins) and optionally `exe_replace` (run another executable instead of a broken launcher). The detector marks a title D3D12
from file or directory names `*dx12*`/`*d3d12*` (five levels deep) or Unreal's `DefaultGraphicsRHI_DX12`, and sets
`GLUON_D3D11=d3dmetal`; results are cached per app id. File names are used because monolithic UE4 executables contain both
D3D11 and D3D12 strings. `GLUON_NO_QUIRKS=1` turns all of it off, to check whether a fix is needed.

### Consequences

- Good: D3D12 titles work from Steam with no manual launch options; fixes are reviewed code with tests.
- Bad: the table needs maintenance as games change; detection by names can misjudge unusual layouts; a title using both
  D3D11 and D3D12 cannot get both DXMT and D3DMetal's `dxgi`.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md) ("Per-game quirks"), [CONTRIBUTING.md](../../CONTRIBUTING.md) (adding a quirk),
[GAMES.md](../GAMES.md). Commits `9851140`, `15daaa2`, `0471509`.
