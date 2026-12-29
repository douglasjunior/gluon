# 0015 — Steam overlay: external shim plus Gluon's OpenGL fix

- Status: Superseded by [0027](0027-own-overlay-shim.md)
- Date: 2026-11-29

## Context and Problem Statement

Valve's `gameoverlayrenderer.dylib` (Shift+Tab, FPS counter) did not see frames from D3DMetal 4 or HDR. After that was
solved, the overlay on an OpenGL (wined3d) game, Guacamelee, lost frame rate over time, from about 100 to 15 fps within
two minutes.

## Considered Options

- Ship without the overlay.
- Use an existing open-source overlay shim, and for the OpenGL title turn the shim off or fix the cause.
- Change winemac.drv (minimize/restore, App Nap and `csmt` were tested and ruled out).

## Decision Outcome

Chosen option: "Shim plus a targeted fix". An external overlay shim, built as `libgluon_overlay_shim.dylib` from a
submodule, bridges D3DMetal 4's `MTL4CommandQueue signalDrawable` to a Metal 3 `presentDrawable` so the overlay sees
frames. The decay was traced with `sample` to the overlay's own per-frame storm of thousands of 128-byte
`glBufferSubData` calls, each flushing a command buffer on Apple's Metal-backed OpenGL.
`components/overlay-glfix/overlay_glfix.c` (`libgluon_overlay_glfix.dylib`) rebinds the overlay's `dlsym` and serves
those calls with an unsynchronized mapped write. Result: no decay over 120 s, overlay visible, no artifacts
(user-verified). Opt-outs: `GLUON_NO_OVERLAY_SHIM=1`, `GLUON_OVERLAY_GLFIX=0`, or the app's overlay toggle.

### Consequences

- Good: the overlay works on D3D9, D3D11 and D3D12 titles; fix is isolated and has a fallback to the real call.
- Bad: one more injected library and a hook on Valve's closed-source overlay that could break on an overlay update; the
  overlay costs about 16% FPS on Little Nightmares (constant, no decay).

## More Information

Commits `db7c747`, `b391431`; analysis in
[diagnoses.md](../../.agents/skills/game-compatibility/references/diagnoses.md#steam-overlay-fps-decay-on-opengl-titles),
[CONFIGURATION.md](../CONFIGURATION.md).
