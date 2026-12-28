# Steam overlay: loading and shim

Measured on the Steam build and machine that [steam-client.md](../../steam-enabler/references/steam-client.md) names, unless a line says otherwise.

## Overlay loading

Proton (checked on commit `164e0ccd`) does nothing special for the overlay: Steam on Linux puts `gameoverlayrenderer.so`
in `LD_PRELOAD`, Proton's `proton` script copies its environment (`self.env = dict(os.environ)`) and every Wine process,
wineserver included, runs with it, so a game without Steamworks has the overlay. The macOS equivalent differs in what
macOS requires: Steam passes the libraries as `STEAM_DYLD_INSERT_LIBRARIES`, a name dyld ignores, so the tool decides
which process gets them. With SIP enabled, the system tools that start Wine drop `DYLD_*`.
Gluon loads the overlay libraries with `dlopen` so the shim applies the overlay's
`__interpose` entries itself and leaves the system libraries alone. The overlay belongs in the game's programs only:
Wine's own programs (`wineserver`, `services.exe`, `explorer.exe`, `conhost.exe`, `winedbg.exe`, `cmd.exe`, ...) never
render the game.

1. The launcher, when Steam passes overlay libraries and `lib/libgluon_overlay_loader.dylib` exists, sets
   `GLUON_GAME_DYLD_INSERT_LIBRARIES` to the loader's path, `GLUON_OVERLAY_SHIM` to the shim and appends the GL fix to
   `STEAM_DYLD_INSERT_LIBRARIES` ([CONFIGURATION.md](../../../../docs/CONFIGURATION.md) has the opt-outs).
   `EnvBuilder` removes inherited `DYLD_INSERT_LIBRARIES` before starting Wine
   ([ADR 0079](../../../../docs/adr/0079-require-a-successful-prefix-boot.md)).
2. `gluon_bridge.exe`, just before it starts the game, sets two Windows variables: `__CX_UNIX_DYLD_INSERT_LIBRARIES`,
   the value of `GLUON_GAME_DYLD_INSERT_LIBRARIES`, and `__CX_UNIX_GLUON_GAME_DIRECTORY`, the Windows form (Wine's
   `wine_get_dos_file_name`) of `STEAM_COMPAT_INSTALL_PATH`, the game's install directory that Steam passes. Wine's
   process creation (`dlls/ntdll/unix/process.c` of the pinned source, "Promote specially prefixed PE variables into the
   Unix environment") turns them into `DYLD_INSERT_LIBRARIES` and `GLUON_GAME_DIRECTORY` for the processes it starts
   from there on: the game and what the game starts. `wineserver`, `wineboot`, `services.exe` and the other helpers
   start earlier or from elsewhere and never get them. The bridge sets neither when `STEAM_COMPAT_INSTALL_PATH` is
   missing or cannot be converted, and says so on stderr (`gluon_bridge:`). The release runtime's entitlements allow
   the variable ([ADR 0023](../../../../docs/adr/0023-developer-id-signed-and-notarized.md)). The `run` and `runinprefix` verbs do not
   use the bridge and get no overlay, and neither does `runprogram`, which is not a Steam verb: Gluon.app starts it
   to open another program in a game's prefix ([ADR 0069](../../../../docs/adr/0069-open-another-program-in-a-games-windows.md)).
3. In each process that inherits the insertion, the loader's constructor acts only when the process's program (argv[1]
   of the Wine process) is inside the game's install directory. Wine names a program the way it was started: the game,
   which Steam starts by its Unix path, as a Unix path (compared with `STEAM_COMPAT_INSTALL_PATH`, case-sensitive, both
   resolved with `realpath` so a symlinked library matches), and a program found through Wine, such as a launcher's
   child or `explorer.exe`, as a Windows path (compared with `GLUON_GAME_DIRECTORY`, without case); both match whole
   path components. A launcher in the game's folder and the game it starts both qualify; every Wine program is outside
   the folder however it is started, and one `gluon: overlay: loader:` line says which program was skipped. In a
   qualifying process it `dlopen`s every library of `STEAM_DYLD_INSERT_LIBRARIES`, then `GLUON_OVERLAY_SHIM`, then calls
   `gluon_overlay_shim_install`. A failure is logged the same way and skipped; with neither directory set nothing loads
   and one `no game directory` line says so.
4. `lsteamclient` loads nothing. When the game uses Steamworks it looks `gluon_overlay_shim_set_active` up in the global
   namespace (the loader loaded the shim with `RTLD_GLOBAL`) and forwards `GameOverlayActivated_t` to it.

`smoke.sh` checks the chain with stand-ins for Valve's overlay and the shim, in a game with and without Steamworks: one
process, the game's, loads each library once, and `wineserver` and Wine's programs load none.

A game without Steamworks has no `GameOverlayActivated_t`, so nothing tells the shim the overlay opened and input is not
blocked while it is open (unvalidated; see STATUS.md).

## Overlay shim

The universal `libgluon_overlay_shim.dylib` exports `gluon_overlay_shim_install(void)` and
`gluon_overlay_shim_set_active(int)`; the launcher sets `GLUON_OVERLAY_SHIM` to it when Steam passes overlay libraries,
unless the user turned it off ([CONFIGURATION.md](../../../../docs/CONFIGURATION.md)), and the loader installs it. It must:

1. **Bridge Metal 4 presents:** D3DMetal 4 presents with `MTL4CommandQueue signalDrawable:` and `[drawable present]`,
   while Valve's overlay hooks the Metal 3 `presentDrawable:`; the shim presents the drawable through Metal 3 so the
   overlay draws on D3DMetal 4 frames.
2. **Support HDR and other drawable formats:** create matching variants of the overlay pipelines for `RGBA8Unorm`,
   `BGRA8Unorm`, `BGRA8Unorm_sRGB`, `RGB10A2Unorm`, `BGR10A2Unorm` and `RGBA16Float` drawables.
3. **Work when the overlay library loads late:** apply its `__interpose` entries after a `dlopen`, and route OpenGL
   presents (`-[NSOpenGLContext flushBuffer]`) to it.
4. **Block game input while the overlay is open**, letting key-up and button-up events through so nothing stays pressed.
5. **Degrade without crashing** when a class, symbol or format is missing.

The OpenGL fix (`libgluon_overlay_glfix.dylib`) stays a separate library so it can be turned off on its own.

### Facts about Valve's overlay

Measured on `gameoverlayrenderer.dylib` of build 1794536281 with `dyld_info -fixups`, `otool -ov`, `strings`,
disassembly and `dlopen` probes:

- Its `__DATA,__interpose` section has 15 entries: CGL/OpenGL present (`CGLFlushDrawable`, `glSwapAPPLE`,
  `CGLChoosePixelFormat`), cursor functions and `CFRunLoopRun`/`CFRunLoopRunInMode`.
- It installs its Metal hooks from a swizzled `-[NSApplication init]` (`steammetalhook_init`). When the library is
  loaded after the application already exists, those hooks are missing until something triggers that code.
- Its shaders are `steamoverlay_vs`, `steamoverlay_update_ps`, `steamoverlay_update_ps_hdr10`,
  `steamoverlay_update_ps_hdr10_pq` and `steamoverlay_nocolor_ps`, with cached pipelines for RGBA8, BGRA8, BGR10A2 and
  RGBA16Float.
- On a present it creates all its pipelines before opening any render encoder, so no overlay encoder exists before the
  first overlay pipeline.
- On Apple Silicon the concrete `MTL4CommandQueue` class implements `signalDrawable:` and `signalEvent:value:`.
- Wine (`winemac.drv`) reads events with `[NSApp nextEventMatchingMask:...]`, where the overlay reads its input, and
  dispatches them through `-[WineApplication sendEvent:]`; it presents OpenGL with `-[NSOpenGLContext flushBuffer]`.
