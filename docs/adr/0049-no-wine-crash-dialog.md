# 0049 — Do not open Wine's crash dialog, and keep winedbg's backtrace

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

When a program crashes, Wine runs `winedbg --auto` (the `AeDebug` key). Its first step is a "Program Error" dialog, and
only after Close does it print a backtrace and end the process. winemac gives a fullscreen window of the active
application the level `NSStatusWindowLevel + 1` (`minimumLevelForActive:` in `cocoa_window.m`), and every Wine process
is its own application, so the dialog of the winedbg process opens behind a crashed fullscreen game. With Grand Theft
Auto: San Andreas fullscreen, `CGWindowList` listed the game's window at level 27 and a "Program Error" dialog at
level 21 below it. The game looks frozen, Steam keeps it running, and the dialog is found only with Cmd+Tab.

Upstream Wine already marks the dialog topmost ("winedbg: Make crash dialog topmost", for fullscreen programs), which
a window manager honours but winemac does not: a topmost window is only level 21 (`kCGDockWindowLevel + 1`). Bringing
the dialog forward needs its application to become the active one, and winemac activates an application only on user
input (`activate_on_following_focus`). Activating on every `SetForegroundWindow` would let any background Wine process
(a launcher, a Steam web helper) take the game's focus, and the end-to-end behaviour could not be verified here: a
test run cannot make a Wine application active without injecting input.

Separately, winedbg's backtrace never reached `last-run.log`. `kernelbase` starts the debugger without
`STARTF_USESTDHANDLES`; winedbg is a console program whose parent is a GUI process with no console, so Wine allocates a
console for it and replaces every standard handle with the console's (`init_console_std_handles`). That console has no
terminal, so the output is lost when the game's output is a file, as with Steam.

## Considered Options

- Leave the dialog: a crash looks like a freeze until the user finds the dialog.
- Make winemac activate the application of any window that becomes Wine's foreground window.
- Lower a fullscreen window's level when Wine's foreground window belongs to another process.
- Turn the dialog off with `ShowCrashDialog = 0`, the setting `winetricks nocrashdialog` applies.

## Decision Outcome

Chosen option: "Turn the dialog off". `patches/wine-cx/no-crash-dialog.patch` sets
`HKCU\Software\Wine\WineDbg\ShowCrashDialog = 0` in `wine.inf` (applied at prefix creation and on a Wine build change,
as for [ADR 0045](0045-emulate-display-mode-changes.md)), so `winedbg --auto` prints its backtrace and ends the crashed
process; Steam sees the game exit. The two winemac options are not taken because the first can move focus away from a
running game and neither could be verified through a real active game from a test; they stay open as the way to show
the dialog again. The dialog's text is unchanged and unused, so it needs no patch.

`patches/wine-cx/debugger-std-handles.patch` passes the crashed process's standard handles to the debugger, so
`kernelbase` keeps them instead of allocating a console (Windows does the same for a console program started with
redirected handles). A GUI sample that crashes now leaves winedbg's `Backtrace:` in `last-run.log`; before, the log held
only the `Unhandled page fault` line. Both patches are also in `patches/wine-upstream`.

### Consequences

- Good: a crashed game ends and Steam shows it as stopped; `last-run.log` has the registers and backtrace to read.
- Bad: no dialog and no "Show Details" file for the user; whoever wants it sets `ShowCrashDialog` to 1.
- Bad: a short-lived "Wine Debugger" console window of winedbg shows while the backtrace is written.
- Bad: other new top-level windows of a process can still open behind a fullscreen window of another process
  ([STATUS.md](../STATUS.md)).

## More Information

[0038](0038-ship-freetype-and-wine-fonts.md), [patches/wine-cx](../../patches/wine-cx),
`tests/samples/fullscreen_crash_test.c`.
