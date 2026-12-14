# 0037 — Ship Wine Mono in the runtime

- Status: Amended by [0057](0057-downloaded-runtimes-and-per-game-variant.md)
- Date: 2026-12-11

## Context and Problem Statement

Some Windows games are .NET programs, or native programs with a .NET (CLR) header, so Windows starts them through
`mscoree.dll`. Wine implements `mscoree` but runs managed code only with Wine Mono. The launcher disabled `mscoree`
(`WINEDLLOVERRIDES=mscoree,mshtml=`) because nothing shipped Mono and an enabled `mscoree` made prefix creation wait for
Wine's download prompt. A game that needs it then fails at load time: Brothers - A Tale of Two Sons (Steam app 225080)
has a mixed-mode `Brothers.exe` whose only `mscoree` import is `_CorExeMain`, and `last-run.log` shows
`err:module:import_dll Library mscoree.dll (which is needed by ...Brothers.exe) not found` followed by
`Importing dlls for ...Brothers.exe failed, status c0000135`.

Wine looks for a shared install of Wine Mono at `<WINEDATADIR>/mono/wine-mono-<version>/` before it ever offers an
installer (`dlls/mscoree/metahost.c`, `get_mono_path_datadir`; `dlls/appwiz.cpl/addons.c`, `install_from_default_dir`).
Both Wine bases Gluon builds expect version 10.4.1 (`MONO_VERSION` in `addons.c`).

## Considered Options

- Keep `mscoree` disabled and fix games one by one (a per-game quirk that enables it, with a download or the user's own
  Mono).
- Download Wine Mono on first run, into the prefix or into Application Support.
- Ship Wine Mono in the runtime, as Proton does, and stop disabling `mscoree`.

## Decision Outcome

Chosen option: "Ship Wine Mono in the runtime". `scripts/stage-mono.sh` extracts the pinned Wine Mono release
(`wine-mono` in `sbom.cdx.json`) into `share/wine/mono/wine-mono-10.4.1/` of every runtime `build.sh` produces (the
default variant and the Wine 11 variant), it is an input of the runtime hash
([0021](0021-content-addressed-prebuilt-runtime.md)), and the launcher no longer disables `mscoree`. There is no
"runtime without Mono" case to support, so the launcher does not check for it; a runtime that lacks the directory is
a build bug that `scripts/smoke.sh` ("Wine Mono runs a .NET exe") reports. `mshtml` stays disabled: Gecko is out of
scope, and disabling it keeps prefix creation from waiting on Gecko's installer prompt.

A per-game skip would repeat for every .NET title and needs a download for the game to start anyway. A first-run
download makes the first launch depend on the network, needs its own pinning, verification and failure handling at
runtime, and leaves a window in which the prefix prompts. The shipped copy is pinned and verified at build time like
every other dependency ([0020](0020-pin-dependencies-with-submodules-and-sbom.md)).

### Consequences

- Good: .NET and mixed-mode games start; no prompt and no download at run time; one pinned source.
- Bad: the archive is 39,590,692 bytes and unpacks to about 231 MB in the runtime tree (`du` of the extracted release),
  which grows `Gluon.app` and the DMG; the DMG delta is in [STATUS.md](../STATUS.md). A new Wine base can expect another
  version (`MONO_VERSION` in `addons.c`), so the pin moves with the Wine base.
- Wine Mono's licenses differ per component (its `COPYING`: MIT, LGPL, Ms-PL, zlib, BSD and one GPL library with an
  exception) and its archive has no license texts; they are listed in [LICENSES.md](../LICENSES.md) with the source.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md), [BUILDING.md](../BUILDING.md), [GAMES.md](../GAMES.md),
[Wine Mono](https://gitlab.winehq.org/mono/wine-mono).
