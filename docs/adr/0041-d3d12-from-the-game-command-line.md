# 0041 — D3D12 detection reads the game's command line

- Status: Accepted
- Date: 2026-12-11

## Context and Problem Statement

[0012](0012-per-game-quirks-and-automatic-d3d12-detection.md) decides "this run is D3D12" from file and directory names
in the install, cached per app id. Some games pick the API by command-line switch instead: Deep Rock Galactic (548430,
Unreal Engine 4) has a Steam launch option that runs `FSD.exe -nohmd -dx12`, and its install has no `*dx12*` or
`*d3d12*` name. The run got DXMT's `dxgi.dll` next to GPTK's `d3d12.dll` and crashed with the same access violation as
The Witcher 3. The same app id also runs Direct3D 11 from its other launch option, so no per-app-id answer is right.

## Considered Options

- Add Deep Rock Galactic to `Quirks.table`: forces D3DMetal for its DirectX 11 option too.
- Ask users to export `GLUON_D3D11=d3dmetal` for that launch option.
- Let the game's own arguments decide, and use the files only when the arguments are silent.

## Decision Outcome

Chosen option: "The arguments decide first". When the arguments after the program contain a switch naming a Direct3D
version, that switch decides the run: `-dx12`, `-d3d12` (Unreal Engine) and `-force-d3d12` (Unity) mean D3D12;
`-dx11`, `-d3d11` and `-force-d3d11` mean it is not, even if the install has D3D12 files. Conflicting switches are
resolved by one fixed rule, Gluon's own: the last one wins. Switches are matched whole and case-insensitively. Without one, the file detection of 0012 applies unchanged. The
argument decision is a function of the current command line only and is never cached; the file scan keeps its
cache; it does not need the program to exist on disk. `D3D12Routing` asks `D3D12Detector` and reports the argument as
the reason in its notice and outcome. An exported `GLUON_D3D11` and `GLUON_NO_QUIRKS=1` still take precedence over both.

This amends the "detector marks a title D3D12 from file names" decision of 0012.

### Consequences

- Good: a game that offers both APIs gets the right `dxgi.dll` for each launch option, with no per-game table entry.
- Bad: only the listed switches are recognised; other spellings (such as `/dx12`), other renderer switches and games
  with another convention are out of scope and still need a quirk or an exported variable.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md) ("Per-game quirks"), [CONFIGURATION.md](../CONFIGURATION.md).
