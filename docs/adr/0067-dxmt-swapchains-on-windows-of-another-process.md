# 0067 — DXMT swapchains on windows of another process, through winemac escapes

- Status: Proposed
- Date: 2026-12-20

## Context and Problem Statement

The Rockstar Games Launcher, which GTA V, GTA IV and Red Dead Redemption 2 start before the game, draws its Social Club
pages with Chromium in a child process that presents through Direct3D 11 into a child window of the launcher's window.
DXMT refused a swapchain on a window of another process ("cross-process swapchain not supported yet"), and Wine 12's
winemac refuses a Metal swapchain on a child window of another process too, so the launcher showed an empty gray window
on the `arm64` variant. A process can draw only into its own layers on macOS; Wine 12 already exports such a layer
through a `CAContext` that the window's process shows with a `CALayerHost` (`macdrv_create_offscreen_swapchain`), but
only for a top-level window.

## Considered Options

- DXMT pull request 166 (Marc-Aurel Zent, closed unmerged) with Wine merge request 11058: every DXMT swapchain asks
  winemac for its layer through `ExtEscape`.
- The same escapes, used by DXMT only for windows of another process; a window of the game's own process keeps the
  Metal view of [0059](0059-dxmt-surface-follows-the-window-on-arm64.md).
- Wait for upstream's interface for cross-process GL and Vulkan, which upstream DXMT means to use instead.

## Decision Outcome

Chosen option: "the same escapes, used only for windows of another process", because it brings the launcher's pages up
now and leaves every game's own window on the path that follows mode changes and keeps its view shown
([0059](0059-dxmt-surface-follows-the-window-on-arm64.md)). Moving every swapchain to the escapes would give the
game's own window a client surface that win32u does not resize. Waiting leaves the launcher, and so the games behind
it, unusable.

`patches/wine-arm64/winemac-metal-surface-escape.patch` adds `MACDRV_ESCAPE_GET_SURFACE` and
`MACDRV_ESCAPE_RELEASE_SURFACE` from merge request 11058 to winemac, and sends the exported layer of a child window to
its root window's process. The layer is placed at the client surface's `monitor_rect`, which win32u keeps relative to
the root's visible rect, the area the host layer covers, so a menu or a frame of the root does not shift the image.
`patches/dxmt/0003-feat-d3d11-present-into-a-window-of-another-process-.patch` uses the escapes for a window of another
process and refuses such a window, as before, when the driver lacks them. winemac's Vulkan surfaces get their layer from
the same function (`vulkan.c`), so a Vulkan surface on a child window of another process is exported and placed the same
way instead of being refused.

The smoke item "DXMT presents into a window of another process, at its place"
(`tests/samples/dxmt_cross_process_test.c`) checks on the `arm64` variant that a second process gets a swapchain on a
child window and on a top-level window of the first, and the place winemac gives each layer.

### Consequences

- Good: Chromium and other renderers in a child process show their image on the `arm64` variant.
- Good: the `cx` variant's winemac has no escapes, so DXMT there behaves as before.
- Bad: the exported layer keeps the size and place it had when the swapchain was created; a window that moves or
  resizes later shows its image at the old rect until its swapchain is created again. `ResizeBuffers` does not ask for
  the rectangle again: the new size is scaled into the old one. Upstream's offscreen swapchain has the same limit for
  top-level windows.
- Bad: a child window that is hidden or destroyed keeps its last image on screen until its swapchain is released.
- Bad: two patches to drop when upstream ships its cross-process interface.

## More Information

- DXMT pull request 166: <https://github.com/3Shain/dxmt/pull/166>.
- Wine merge request 11058: "winemac: Implement ExtEscape queries for Metal layer creation and release".
- [0059](0059-dxmt-surface-follows-the-window-on-arm64.md): the surface DXMT presents into on the game's own window.
