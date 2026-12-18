# 0059 — The surface DXMT presents into follows its window on the arm64 variant

- Status: Accepted
- Date: 2026-12-17

## Context and Problem Statement

With emulated mode changes ([0045](0045-emulate-display-mode-changes.md)) a game that asks for a fullscreen mode the
Mac lacks gets a window of the mode's virtual size, and win32u maps it to the raw rect of the display. Just Cause 2
(D3D10, DXMT) on the `arm64` variant starts at a saved 1280x832 on a 1470x956-point screen. A `WINEDEBUG` trace shows
the mode change working (`set_winstation_monitors virt (0,0)-(1280,832) raw (0,0)-(1470,956)`, the window moved to the
virtual rect), yet the image and the Steam overlay, which draws into the same drawable, filled 1280x832 points in the
top-left corner.

Wine 12 gives each window's Metal view to a client surface. win32u resizes a surface with every move, resize and mode
change of its window (`update_client_surfaces`) only while the surface is on its list of used surfaces, which only the
internal `use_window_client_surface` joins. DXMT's `winemetal.so` looks the view up through the `macdrv_functions` table
that `patches/wine-arm64/winemac-dxmt-metal-view.patch` exports, and the table's `get_win_data` created a raw client
surface that was never marked as used: its view kept the size it had when the game created its swapchain, before the
mode change. Changing the resolution inside the game worked because DXMT then asked for a new surface. The same function
also created and kept a new surface on every call.

## Considered Options

- Make the table's `get_win_data` call a new `WineWindow` method that resizes the view when the mode changes.
- Have the launcher or the game's quirk avoid emulated mode changes for DXMT games.
- Export `use_window_client_surface` from win32u to display drivers and mark the surface DXMT receives as used, one
  surface per window.

## Decision Outcome

Chosen option: "Export `use_window_client_surface`", because it makes this surface follow its window through the same
path as the OpenGL and Vulkan surfaces: win32u calls the driver's `update` callback, which sets the view frame from the
raw monitor rect (`client->monitor_rect`), and `CAMetalLayer` scales the drawable to the view, which win32u has already sized to the mode's aspect ratio. Nothing in winemac has to
know about modes or scaling, and the Steam overlay follows because it draws into the same drawable. Proton's fullscreen
hack and upstream Wine's emulated modes ([0045](0045-emulate-display-mode-changes.md)) both keep the game's own size
and scale the final image to the display; this keeps that division, with win32u deciding the rects. The first option
duplicates win32u's rect computation in the driver, the second gives up the 4:3 and other modes that 0045 provides.

- `patches/wine-arm64/win32u-export-use-client-surface.patch` declares `use_window_client_surface` `W32KAPI` in
  `include/wine/gdi_driver.h`, beside `update_client_surfaces` and `detach_client_surfaces`.
- `winemac-dxmt-metal-view.patch` keeps one client surface per window in a list owned by the driver, created by the
  first `get_win_data` call, marked as used and reused by later calls. `macdrv_DestroyWindow` drops the list's reference;
  win32u has detached the surface, and so disposed its view, before it calls the driver.

### Consequences

- Good: the DXMT image and the overlay fill the display after an emulated mode change, at any saved resolution.
- Good: a window has one surface for DXMT, not one per `get_win_data` call.
- Bad: Gluon carries a second Wine patch to rebase, a one-line change to a header.
- Good: a mode with another aspect ratio than the display is letterboxed, not stretched. win32u's virtual-to-raw
  mapping places the view at the raw rect that keeps the mode's aspect ratio, so `CAMetalLayer`'s default gravity fills
  a view that already has the right proportions. At 1024x768 on a 1470x956-point display the trace shows
  `monitor_rect (98,0)-(1373,956)` and the image is centred with black bars left and right.

## More Information

[winemac-dxmt-metal-view.patch](../../patches/wine-arm64/winemac-dxmt-metal-view.patch),
[win32u-export-use-client-surface.patch](../../patches/wine-arm64/win32u-export-use-client-surface.patch),
[STATUS.md](../STATUS.md). The `cx` variant creates every client surface on win32u's list of surfaces to update
(`client_surface_create` in its `dlls/win32u/window.c`), so it does not need this.
