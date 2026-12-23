# 0051 — Load the Steam overlay in the game's process, with or without Steamworks

- Status: Accepted
- Date: 2026-12-12

## Context and Problem Statement

Steam passes the overlay libraries to the compatibility tool as `STEAM_DYLD_INSERT_LIBRARIES` (plus
`SteamOverlayGameId` and `ENABLE_VK_LAYER_VALVE_steam_overlay_1`). Patch `0004` of the `lsteamclient` series loaded
them, and Gluon's shim, from inside `lsteamclient` ([ADR 0026](0026-own-lsteamclient-patches.md),
[ADR 0027](0027-own-overlay-shim.md)). `lsteamclient` loads only when the game initializes Steamworks, so a game
without `steam_api.dll` never got the overlay: Grand Theft Auto: San Andreas (12120, 32-bit Direct3D 9 on wined3d)
plays, its process has no overlay library and `last-run.log` has no `gluon: overlay:` line, and Shift+Tab does nothing.
On Linux, Steam puts the overlay in `LD_PRELOAD` and Proton passes its environment on unchanged, so every Wine process
has it and every game gets the overlay.

No ADR, spec section, comment or commit message gives a reason for loading from `lsteamclient`. The loader came with the
earlier external patch series (ADR 0008) and was kept when the series was rewritten ([ADR 0026](0026-own-lsteamclient-patches.md)),
at a time when only Steamworks games were tested. The constraints that exist are different ones, and the design has to
respect them:

- `/usr/bin/arch` and `/usr/bin/env`, through which the launcher starts Wine, are SIP-protected and drop `DYLD_*`
  (`WineCommand.swift`); Steam hands over `STEAM_DYLD_INSERT_LIBRARIES` instead, which survives.
- The shim was written and validated for a `dlopen`ed overlay: it applies the overlay's `__interpose` entries itself,
  skips system libraries (`interpose.c`), and starts its late Metal hooks (`metal3_trigger.m`). Insertion by dyld would
  apply the interposes to the shared cache as well, which nothing has validated.
- The release runtime's entitlements allow `DYLD_*` variables and foreign libraries, so insertion into Wine's own
  processes works in the DMG ([ADR 0023](0023-developer-id-signed-and-notarized.md)).
- Wine's helpers (`wineserver`, `wineboot`, `services.exe`, `winedevice.exe`, `explorer.exe`) have no use for an overlay;
  each would open Steam's IPC and create a Metal device for nothing, which has not been measured.
- The pinned Wine source promotes a Windows variable named `__CX_UNIX_<NAME>` in the environment of a process it
  starts to `<NAME>` in that process's Unix environment (`dlls/ntdll/unix/process.c`, "Promote specially prefixed PE
  variables into the Unix environment"), in the process it starts, not in the one that sets it.

## Considered Options

Where the overlay is loaded:

- **A. Keep the loader in `lsteamclient`** and make `lsteamclient` load for every game (a stub `steam_api`). Rejected:
  it would fake Steamworks for games that do not use it.
- **B. Proton's way: `DYLD_INSERT_LIBRARIES` for the whole Wine tree**, set by the launcher. Rejected: it loads the
  overlay and the shim into `wineserver` and the services, `arch` and `env` strip the variable so it must be re-applied
  after them as for `DYLD_FALLBACK_*`, and dyld would apply the overlay's interposes itself, a path the shim never ran.
- **C. Insert a Gluon loader into the game's process only**, from `gluon_bridge.exe` through the variable promotion of
  Wine's process creation; the loader `dlopen`s what `lsteamclient` used to load, in the same way.
- **D. Change Wine** to load the overlay at the start of the target process. Rejected: it needs a full Wine rebuild for
  what the bridge can already do.

Option C inserts the loader into the game and into everything the game starts, Wine's `explorer.exe`, `conhost.exe`,
`winedbg.exe` and `cmd.exe` among them. Which of those processes the loader acts in:

- **E. Skip Wine's programs by path**, those under `C:\windows\`. Rejected: it names Wine's layout and so is a list
  of what to exclude; a Wine program started by a bare name, from another drive or from a prefix with another layout
  gets the overlay, and every new helper is a new case.
- **F. Act only in the game's programs: those whose Windows path is inside the game's install directory.** Chosen. The
  directory is the one Steam gives the tool (`STEAM_COMPAT_INSTALL_PATH`, a Unix path). Wine names a program the way it
  was started: the game as a Unix path (measured: argv[1] of the game's process is the path Steam passed), programs it
  finds itself as Windows paths. The loader therefore compares a Unix program with the Unix directory, and a Windows
  program with the Windows directory, which the bridge converts with Wine's own `wine_get_dos_file_name` because only
  Wine knows the drive letters; converting a Windows path to Unix in the loader would mean rebuilding that mapping from
  `dosdevices`. A
  launcher in the game's folder and the game it starts both qualify, and every Wine program is outside the folder,
  however it is started.
- **G. Only the bridge's direct child.** Rejected: many games start from a launcher that starts the real executable,
  and the executable is then a grandchild.
- **H. Strip the promoted variable in Wine's process creation for programs from `system32`.** Kept as the option if
  a program of the game itself must be excluded: it needs a Wine patch in both variants and a rebuild, and it is again a
  list of Wine's programs, so F does not need it.

## Decision Outcome

Chosen options: "C" and "F". This amends ADR 0026 (the series loses its loader patch) and ADR 0027 (the shim is
installed by the loader, not by `lsteamclient`).

`components/overlay-loader` builds `libgluon_overlay_loader.dylib` (universal, exports nothing); its constructor is the
logic of the removed patch `0004` as a unit-tested C function, so the overlay is loaded in exactly the way the shim was
validated. The launcher offers the loader to `gluon_bridge.exe`, which hands the game the loader and the game's
directory just before it creates the game's process. Wine's helpers exist before that point or are not children of the
bridge. The steps, the variables and their failure behavior are in
[overlay.md](../../.agents/skills/overlay-shim/references/overlay.md#overlay-loading). Patch `0004-macos-overlay-loader.patch` is
removed and the series renumbered; the callback forwarding patch (now `0004`) still finds
`gluon_overlay_shim_set_active` in the global namespace, so Steamworks games keep input blocking.

### Consequences

- Good: the overlay loads in every game Steam starts, with or without Steamworks, in launcher chains inside the game's
  folder, and in no Wine program; a game that uses Steamworks goes through the same path, so there is one loading path
  and no double load.
- Good: no Wine rebuild; the change is the launcher, the bridge, one new small library and a smaller patch series.
- Good: loading is tested with stand-in libraries, in a unit test, in a real insertion into a process, and in
  `smoke.sh` in a game with and without Steamworks.
- Bad: it depends on Wine's `__CX_UNIX_` promotion, which a Wine update could drop; `smoke.sh` fails then.
- Bad: a game run without Steam's `STEAM_COMPAT_INSTALL_PATH` gets no overlay; the bridge says so.
- Bad: the loader runs before Wine's `main`, earlier than `lsteamclient` did; the shim handles Wine's driver and
  `NSApplication` appearing later (its notes in `input_block.m` and `metal3_trigger.m`) but that order was not run
  before this ADR. Validated through Steam: see STATUS.md.
- Bad: a game without Steamworks never receives `GameOverlayActivated_t`, so the shim is not told when the overlay
  opens and does not block game input meanwhile. Open: STATUS.md.

## More Information

[overlay.md](../../.agents/skills/overlay-shim/references/overlay.md#overlay-loading), [ARCHITECTURE.md](../ARCHITECTURE.md).
