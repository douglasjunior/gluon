# 0006 — One graphics backend per Direct3D version

- Status: Accepted
- Date: 2026-11-29

## Context and Problem Statement

Proton maps every Direct3D version to Vulkan (DXVK, vkd3d-proton). On macOS, Vulkan is not native: the options are
MoltenVK or KosmicKrisp (Vulkan on Metal), which adds a translation hop. Which backend should each Direct3D version use?

## Considered Options

- DXVK and vkd3d-proton everywhere, over KosmicKrisp or MoltenVK (Proton's model).
- DXMT for D3D10/11, D3DMetal for D3D12, wined3d for D3D9.
- D3DMetal for everything.

## Decision Outcome

Chosen option: "DXMT for D3D10/11, D3DMetal (user-imported GPTK) for D3D12, wined3d for D3D9", selectable per game with
`GLUON_D3D9`, `GLUON_D3D11` and `GLUON_D3D12` ([CONFIGURATION.md](../CONFIGURATION.md)).

- DXMT translates D3D to Metal in one hop with a persistent shader cache; DXVK over a Vulkan layer takes two hops.
- D3DMetal is the only working D3D12 path today, and cannot be redistributed ([0032](0032-gptk-import-only-no-redistribution.md)).
- wined3d (OpenGL) is the only working D3D9 path. DXVK D3D9 over MoltenVK was prototyped and rendered in grayscale
  (user-verified; `MVK_CONFIG_*` and DXVK options did not fix it), so it is parked as experimental.
- vkd3d-proton and DXVK are still shipped as opt-in alternatives; a free D3D12 path (vkd3d-proton on KosmicKrisp) is on
  the backlog but KosmicKrisp is not staged and its Vulkan feature coverage is untested.

### Consequences

- Good: the fastest working path per API; D3D11 works out of the box with no Apple download.
- Bad: D3D12 needs the user to import GPTK; a title mixing D3D11 and D3D12 cannot use DXMT and D3DMetal's `dxgi.dll` at
  once (see [0012](0012-per-game-quirks-and-automatic-d3d12-detection.md)); D3D9 depends on OpenGL, which Apple deprecates.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md) (backend matrix), [PERFORMANCE.md](../PERFORMANCE.md), parked D3D9 prototype and the
FOSS D3D12 assessment in [STATUS.md](../STATUS.md).
