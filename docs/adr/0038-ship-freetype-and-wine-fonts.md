# 0038 — Ship FreeType and Wine's fonts

- Status: Accepted
- Date: 2026-12-11

## Context and Problem Statement

Wine was configured `--without-freetype`, so its font engine was missing and `make install` skipped Wine's own fonts.
Without a font engine Wine cannot measure text, and the average character width of the dialog font is 0. Win32 sizes
dialogs, message boxes and controls in dialog units that come from that width, so they open about 1 px wide with no
text. Grand Theft Auto: San Andreas opens its "Device Selection" dialog at 1x33 px (seen through `CGWindowList`) and
waits for input nobody can give. Every game launcher, installer and message box has the same problem.

## Considered Options

- Keep the Wine build without FreeType and work around single games.
- Link the host's Homebrew FreeType.
- Build FreeType like GnuTLS and ship it with Wine's fonts.

## Decision Outcome

Chosen option: "Build FreeType like GnuTLS and ship it with Wine's fonts". FreeType 2.13.3 is a pinned archive in
`sbom.cdx.json`, built for x86_64 without its optional codecs (no zlib, bzip2, PNG, Brotli or HarfBuzz) by
`scripts/build-wine-libs.sh`, which now owns every x86_64 library Wine loads at run time (nettle, GnuTLS, FreeType).
Wine is configured `--with-freetype`, which makes a missing FreeType a configure error. The runtime gets
`lib/libfreetype.6.dylib`, found through `DYLD_FALLBACK_LIBRARY_PATH` like GnuTLS, and Wine's `fonts/*.ttf` (Tahoma,
MS Sans Serif, System, Marlett and others) in `share/wine/fonts`. Fonts installed on the Mac come from Wine's CoreText
discovery in `win32u/freetype.c`, so Gluon ships no other fonts.

FreeType is licensed under the FTL or GPL-2.0-only; Gluon uses the FTL, which asks for an acknowledgement in the
distribution documentation, given in [LICENSES.md](../LICENSES.md).

The launcher no longer disables `winedbg.exe`. The override was added because a crash made winedbg wait for good while
spawning `conhost.exe`; winedbg's first step is a "Program Error" dialog, which was invisible without fonts. With
FreeType the dialog has a size, but a fullscreen game window stays in front of it: the game looks frozen and Steam keeps
it running until the user finds the dialog. `WineSettings.ensure` therefore writes
`HKCU\Software\Wine\WineDbg\ShowCrashDialog = 0` in every prefix, the setting `winetricks nocrashdialog` applies. With
it `winedbg --auto` ends the crashed process without asking: Grand Theft Auto: San Andreas, aborting on a missing
`winegstreamer` export, exits about 7 s later through Steam with no Wine process left, and its last-run.log keeps the
abort line.

### Consequences

- Good: Win32 dialogs, message boxes and launchers have a size and text.
- Good: one script owns the x86_64 libraries Wine dlopens, with one stamp over the pins and the build flags.
- Bad: the runtime grows by about 0.75 MB for `libfreetype` and 0.9 MB for Wine's fonts, and FreeType joins the
  pinned components Gluon must keep up to date.
- Bad: with no PNG support FreeType cannot load embedded color bitmap fonts, so color emoji fonts are not drawn.
- Bad: a crash shows no dialog; the game just closes, and its last-run.log has the abort or page-fault line but
  not winedbg's backtrace.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md), [BUILDING.md](../BUILDING.md), [LICENSES.md](../LICENSES.md),
[0020](0020-pin-dependencies-with-submodules-and-sbom.md).
