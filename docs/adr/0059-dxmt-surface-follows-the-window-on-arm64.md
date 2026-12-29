# 0059 — The surface DXMT presents into follows its window on the arm64 variant

- Status: Accepted
- Date: 2026-12-17

## Context and Problem Statement

With emulated mode changes ([0045](0045-emulate-display-mode-changes.md)) a game that asks for a fullscreen mode the Mac
lacks gets a window of the mode's virtual size, and win32u maps it to the raw rect of the display. On the `arm64`
variant a DXMT game whose swapchain was created before the mode change drew into a view that kept its creation size: the
image and the Steam overlay, which draws into the same drawable, covered only the top-left part of the display (measured
in
[diagnoses.md](../../.agents/skills/game-compatibility/references/diagnoses.md#dxmt-fullscreen-scaling-after-an-emulated-mode-change-arm64)).

Wine 12 gives each window's Metal view to a client surface. win32u resizes a surface with every window position change
(`update_client_surfaces`) only while the surface is on its list of used surfaces, which only the internal
`use_window_client_surface` joins. DXMT's `winemetal.so` looks the view up through the `macdrv_functions` table that
`patches/wine-arm64/winemac-dxmt-metal-view.patch` exports. It calls the table's `get_win_data` and `release_win_data`
in a swapchain's constructor, builds the swapchain's Metal view in the surface's view and drops that view in the
swapchain's destructor; it never names the window again. The table's `get_win_data` created a raw client surface that
was never marked as used and was kept for ever, one per call. Two swapchains on one window are possible in DXMT, which
does not refuse the second, and `WineContentView` hands both the same Metal view, so a surface shared by a window would
let the first swapchain's release tear down the view of the second.

## Considered Options

- Make the table's `get_win_data` call a new `WineWindow` method that resizes the view when the mode changes.
- Have the launcher or the game's quirk avoid emulated mode changes for DXMT games.
- Export `use_window_client_surface` from win32u to display drivers and mark the surface DXMT receives as used, one
  surface per window.
- The same export, one surface per swapchain, ended with the swapchain's Metal view.

## Decision Outcome

Chosen option: "Export `use_window_client_surface`, one surface per swapchain", because it makes this surface follow its
window through the same path as the OpenGL and Vulkan surfaces: win32u calls the driver's `update` callback, which sets
the view frame from the raw monitor rect (`client->monitor_rect`), and `CAMetalLayer` scales the drawable to the view.
Nothing in winemac has to know about modes or scaling, and the Steam overlay follows because it draws into the same
drawable. Proton's fullscreen hack and upstream Wine's emulated modes ([0045](0045-emulate-display-mode-changes.md))
both keep the game's own size and scale the final image to the display; this keeps that division, with win32u deciding
the rects. The first option duplicates win32u's rect computation in the driver, the second gives up the 4:3 and other
modes that 0045 provides, and the third shares a Metal view between two swapchains of a window.

- `patches/wine-arm64/win32u-export-use-client-surface.patch` declares `use_window_client_surface` `W32KAPI` in
  `include/wine/gdi_driver.h`, beside `update_client_surfaces` and `detach_client_surfaces`.
- `winemac-dxmt-metal-view.patch` creates a used client surface in each `get_win_data` call, and only for a handle that
  is still a window, since handles are recycled. The table's slots for creating and releasing the Metal view bind the
  view to its surface, so that releasing the view drops the driver's reference to the surface. `macdrv_DestroyWindow`
  drops the surfaces left for its window; win32u has detached them, and so disposed their views, before it calls the
  driver. The list of surfaces is the driver's, not a field of `struct macdrv_win_data`, because child windows have
  none.

### Consequences

- Good: the DXMT image and the overlay fill the display after an emulated mode change, at any saved resolution.
- Good: a surface lives as long as its swapchain, so none is created and kept for every `get_win_data` call.
- Good: two swapchains of a window have a Metal view each; ending one does not affect the other.
- Good: a mode with another aspect ratio than the display is letterboxed, not stretched, because win32u's
  virtual-to-raw mapping already places a view of the mode's aspect ratio. That `CAMetalLayer`'s default gravity then
  fills the view is not read from code; it is what the traces and screenshots in STATUS show.
- Bad: Gluon carries a second Wine patch to rebase, a one-line change to a header.
- Bad: the driver keeps its own list and lock, and a window destroyed while a swapchain is being created is a race that
  only the second window check in the patch closes.

## More Information

[winemac-dxmt-metal-view.patch](../../patches/wine-arm64/winemac-dxmt-metal-view.patch),
[win32u-export-use-client-surface.patch](../../patches/wine-arm64/win32u-export-use-client-surface.patch),
[diagnoses.md](../../.agents/skills/game-compatibility/references/diagnoses.md#dxmt-fullscreen-scaling-after-an-emulated-mode-change-arm64).
The `cx` variant creates every client surface on win32u's list of surfaces to update (`client_surface_create` in its
`dlls/win32u/window.c`), so it does not need this. The smoke item "DXMT's surface follows its window and ends with its
swapchain" (`tests/samples/dxmt_surface_test.c`) checks the mechanism.
