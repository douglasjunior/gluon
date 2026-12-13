# 0043 — Ship Wine Gecko in the runtime

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

Some Windows programs embed an HTML view, which Windows provides through `ieframe.dll` and `mshtml.dll`. Wine implements
both but renders with Wine Gecko, a separate Mozilla-based engine. The launcher disabled `mshtml`
(`WINEDLLOVERRIDES=mshtml=`) because nothing shipped Gecko and an enabled `mshtml` made prefix creation wait for Wine's
download prompt ([0037](0037-ship-wine-mono.md) removed the same override for `mscoree` once Wine Mono shipped and left
this one, with Gecko out of scope). A program that needs it then fails when it opens its HTML view: Sniper Elite 4's
32-bit launcher loads `ieframe.dll`, logs `fixme:ieframe:bind_to_object BindToObject failed: 800401e4`
and crashes with an access violation before it shows a window; `mshtml` is disabled in that run.

Wine looks for a shared install of Wine Gecko at `<WINEDATADIR>/gecko/wine-gecko-<version>-<arch>/` before it ever
offers an installer (`dlls/mshtml/nsembed.c`, `find_wine_gecko_datadir`; `dlls/appwiz.cpl/addons.c`). Wine CX 26.3 and
the Wine 11 variant both expect version 2.47.4 (`GECKO_VERSION` in `addons.c`), with `x86` for 32-bit processes and
`x86_64` for 64-bit ones.

## Considered Options

- Keep `mshtml` disabled and make each such program work around it (a per-game quirk).
- Download Wine Gecko on first run, into the prefix or into Application Support.
- Ship Wine Gecko in the runtime, as Proton does, and stop disabling `mshtml`.

## Decision Outcome

Chosen option: "Ship Wine Gecko in the runtime", for the reasons [0037](0037-ship-wine-mono.md) gives for Wine Mono: a
per-game skip repeats for every program with an HTML view and cannot make the program work, and a first-run download
makes the first launch depend on the network and needs its own pinning, verification and failure handling. The two
add-ons are staged by one script, `scripts/stage-wine-addons.sh`, into `share/wine/mono/` and `share/wine/gecko/` of
every runtime `build.sh` produces; both Gecko archives (`wine-gecko-x86`, `wine-gecko-x86_64`) are pinned in
`sbom.cdx.json` and are inputs of the runtime hash ([0021](0021-content-addressed-prebuilt-runtime.md)). The launcher
disables neither `mscoree` nor `mshtml`; with both add-ons shipped there is no "runtime without add-ons" case to
support, so it does not check for one, and `scripts/smoke.sh` reports a runtime that lacks them ("Wine Gecko hosts an
HTML document").

This changes the part of 0037 that kept `mshtml` disabled ("Gecko is out of scope"); the rest of 0037 stands, so its
status is `Amended by 0043`.

### Consequences

- Good: programs with an embedded HTML view start; no prompt and no download at run time; one script and one pinned
  source per add-on archive.
- Bad: the two archives are 43,025,064 bytes (x86) and 41,935,496 bytes (x86_64) and unpack to about 225 MB (`du` of
  the two extracted releases) in the runtime tree, which grows `Gluon.app` and the DMG by that much (the compressed DMG
  delta was not measured). A new Wine base can expect another version (`GECKO_VERSION`), so the pins move with the Wine
  base.
- Licenses: Wine Gecko is Mozilla code under MPL-2.0, plus FFmpeg libraries (`mozavcodec.dll`, `mozavutil.dll`) under
  LGPL-2.1-or-later; both apply, each to its own files, so `sbom.cdx.json` lists them as separate licenses and not as
  an `OR` expression (nothing here is a choice). The archives carry no license texts, and neither does Wine Mono's, so
  the stager copies none for either: it installs each release unmodified, as pinned. The licenses, their scope and the
  source are in [LICENSES.md](../LICENSES.md), which ships in the DMG's `Licenses` folder with the source offer
  (`scripts/package-app.sh`), and the source is the unmodified upstream release.

## More Information

[0037](0037-ship-wine-mono.md), [ARCHITECTURE.md](../ARCHITECTURE.md), [BUILDING.md](../BUILDING.md),
[Wine Gecko](https://gitlab.winehq.org/wine/wine-gecko).
