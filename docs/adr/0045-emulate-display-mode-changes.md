# 0045 — Emulate display mode changes in every prefix

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

Older games pick a fullscreen mode from the modes the display reports, usually 640x480, 800x600 or 1024x768. winemac
lists the host's own modes (`CGDisplayCopyAllDisplayModes`), and a Retina Mac has no 4:3 mode. Grand Theft Auto: San
Andreas (D3D9, wined3d) stops at "Cannot find 800x600x32 video mode" on a Mac with one built-in display. Mirror's Edge
draws its 1280x720 fullscreen mode in the top-left corner of the display (STATUS.md).

Proton never changes the real display mode: it reports a list of standard modes and scales the game's image to the
display, which is what the fullscreen hack of Wine's X11 driver did. Upstream Wine replaced the hack with display
settings virtualization in win32u (`dlls/win32u/sysparams.c`): `add_modes` and `get_virtual_modes` add the standard
modes to the driver's list when the driver reports a single mode or when the option `EmulateModeset` is true, and with
the option `ChangeDisplaySettings` succeeds without calling the driver while the
`D3DKMT_ESCAPE_SET_PRESENT_RECT_WINE` escape scales the fullscreen image. Wine reads the option from
`HKCU\Software\Wine\X11 Driver`, shared by every display driver. Setting it by hand in a game prefix made San Andreas
start fullscreen, scaled to the whole display.

## Considered Options

- Patch winemac to synthesize 4:3 modes and scale itself.
- Set the option for single games through `Quirks.table`.
- Have the launcher write the option into every prefix on each launch.
- Make the option a default of Gluon's Wine, in `wine.inf`.

## Decision Outcome

Chosen option: "Make the option a default of Gluon's Wine, in `wine.inf`". `patches/wine-cx/emulate-modeset.patch`
adds `HKCU\Software\Wine\X11 Driver\EmulateModeset = "Y"` to the `AddReg` sections of `loader/wine.inf.in`. wineboot
applies `wine.inf` when it creates a prefix and again when the Wine build changes, which is how Wine ships every other
default (`AeDebug`, fonts, DirectX versions), so a new prefix, an old one after a Gluon update and a prefix whose
registry was reset all hold it, and the launcher does not write Wine settings or check `user.reg` at each launch. The
cause is shared by every game that changes the display mode, so there is no per-game entry, and the patch only sets a
default for the mechanism upstream built for this. Existing prefixes pick it up on the first launch after the update.

### Consequences

- Good: games that ask for 4:3 or other modes the Mac does not offer start, and their fullscreen image is scaled to the
  display like in Proton.
- Good: the display's real mode is never changed, so a crashed game cannot leave the Mac in another resolution.
- Bad: a game that reads the display's refresh rate or mode list sees Wine's standard list, not the host's.
- Bad: scaling is done by Wine, so its filtering and aspect handling are the only choices the user has.
- Bad: Gluon carries one more Wine patch to rebase on each Wine update (a three-line change to `wine.inf.in`).

## More Information

[STATUS.md](../STATUS.md), [patches/wine-cx](../../patches/wine-cx).
