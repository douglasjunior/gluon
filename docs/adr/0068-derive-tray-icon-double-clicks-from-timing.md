# 0068 — Tray icon double clicks are derived from click timing

- Status: Proposed
- Date: 2026-12-20

## Context and Problem Statement

Wine's macOS driver shows a Windows tray icon (`Shell_NotifyIcon`) as an `NSStatusItem` and turns its mouse events into
window messages in `dlls/winemac.drv/systray.c`. It decided a double click from `[NSEvent clickCount]`. On macOS 27 a
`WINEDEBUG=+systray` trace of the Rockstar Games Launcher's icon showed every press arriving with a click count of 1,
even for fast double clicks, so the owner window never received `WM_LBUTTONDBLCLK`. The launcher opens its window only
on that message, so clicking its icon did nothing, and with the game closed there was no other way back to it.

## Considered Options

- Keep the click count and read it elsewhere (for example from `CGEvent`'s click-state field).
- Derive the double click in `systray.c` from the time and distance of two presses.
- Ask the launcher's users to double click differently, or to use another entry point.

## Decision Outcome

Chosen option: "derive the double click in `systray.c`", because it does not depend on what macOS reports for a status
item and it is how Windows produces double clicks: win32u (`message.c`) turns a press into a double click when the same
button was pressed again on the same window within `NtUserGetDoubleClickTime()` and within `SM_CXDOUBLECLK` and
`SM_CYDOUBLECLK` of the previous press, and a double click resets that state so a third press is a plain one. The
approach comes from WineHQ's own logic in win32u, applied per tray icon (`struct tray_icon` keeps the last press's
message, time and point). The time of a press is its `NSEvent`'s own, carried in the status item mouse event in place
of the click count: the driver thread sends messages to the icon's owner between presses, so the time it handles an
event can be far from the time of the click.

`patches/wine-arm64/winemac-tray-double-click.patch` and `patches/wine-cx/winemac-tray-double-click.patch` change
`systray.c`, the status item event in `macdrv_cocoa.h` and `cocoa_status_item.m`; the two variants share the code but
not the surrounding lines.

### Consequences

- Good: the Rockstar Games Launcher opens from its tray icon (measured: `WM_LBUTTONDBLCLK` arrives and the window
  appears), on the `arm64` variant, with the double click timed when the driver handles the press. The `cx` variant and
  the timing by the `NSEvent`'s time are not measured.
- Good: the double-click time and distance follow the Windows settings of the prefix.
- Bad: two patches to drop when macOS reports the click count again or upstream Wine derives the double click itself.
- Bad: right and control clicks on tray icons still produce no event in the same trace; that is a separate, undiagnosed
  defect ([STATUS.md](../STATUS.md)).
