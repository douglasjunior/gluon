# 0040 — Valve's steamclient DLLs are the loaded modules and lsteamclient runs behind them

- Status: Accepted
- Date: 2026-12-11

## Context and Problem Statement

Mirror's Edge (app 17410, 32-bit, SteamStub 3.x) stops with "Application load error 3:0000065432". A `+reg,+file`
trace shows the stub reading `HKCU\Software\Valve\Steam\ActiveProcess\SteamClientDll` (Gluon's bridge set it to
`C:\windows\syswow64\lsteamclient.dll`), loading that module, then opening the file and reading it: the stub validates
the Steam client binary it was pointed at, and Wine's builtin `lsteamclient.dll` is not one.

An experiment on a local build showed the other half of the problem. With Valve's real `steamclient.dll` and
`steamclient64.dll` (from the same `bins_misc_ubuntu12` package as `Steam.dll`, [0039](0039-valve-legacycompat-files-fetched-from-valve.md))
in `C:\Program Files (x86)\Steam\`, the registry pointing at them and an `steamclient.so` link added, the stub passed.
Wine then loaded the path as a builtin, because Gluon shipped copies of `lsteamclient.dll` named `steamclient.dll` and
`steamclient64.dll` and set `steamclient=b` and `steamclient64=b`; the game crashed in `create_win_interface`.
`lsteamclient`'s in-module allocator (`get_mem_from_steamclient_dll`, for Mafia II, which "depends on SteamClient
interface pointer to point inside native Windows steamclient.dll") carves the `.data` section of the module called
`steamclient.dll` for interface objects and vtables. It is written for Valve's native image; in Gluon that module was
`lsteamclient` itself, so it overwrote its own statics.

How Proton does it (Proton `164e0cc`, Valve's Wine at the commit its `wine` submodule names, `ef2ba03`; both are
LGPL-2.1-or-later where this ADR quotes Wine code):

- The `proton` script copies Valve's `steamclient.dll`, `steamclient64.dll`, `Steam.dll` and others from Steam's
  `legacycompat` folder into `C:\Program Files (x86)\Steam\` of the prefix, and its `wine.inf` points `ActiveProcess`
  `SteamClientDll` and `SteamClientDll64` there.
- Valve's Wine has no builtin of that name. `dlls/ntdll/loader.c` `build_module()` recognises a module whose base name is
  `steamclient`, `steamclient64`, `gameoverlayrenderer` or `gameoverlayrenderer64`, loads `lsteamclient.dll` (once),
  and calls `unix_steamclient_setup_trampolines` (`dlls/ntdll/unix/loader.c`). That function makes `.text` of the native
  image writable and overwrites each of its named exports that `lsteamclient` also exports, and its entry point, with
  `mov reg, <lsteamclient address>; jmp reg`. A 32-bit `steamclient.dll` is then loaded with its imports left
  unresolved and with the `ImageBase` of its header set back to the one in the file; a 64-bit `steamclient64.dll`
  resolves its imports, with `import_dll()` sending `tier0_s64.dll` and `vstdlib_s64.dll` to `ntdll.dll`, but its entry
  point is not called (`LDR_DONT_CALL_DLLMAIN`).
- So a game, its DRM and `lsteamclient`'s allocator all see Valve's genuine file and image (headers, sections, `.data`
  for Mafia II's pointer) while every call into it runs `lsteamclient`. Its own code never runs.

## Considered Options

- Keep the builtin copies and make `lsteamclient` behave: fake the file the stub reads. Rejected: it is the very
  workaround the stub defeats, and `lsteamclient`'s allocator would still be wrong.
- Patch `lsteamclient` to skip the in-module allocator. Rejected: Mafia II needs it, and the DRM check still fails.
- Load Valve's DLL as it is and run its code. Rejected: it talks to the Windows Steam client, which is not there.
- Mirror Proton: Valve's DLLs as the loaded modules, `lsteamclient` behind trampolines in the loader.

## Decision Outcome

Chosen option: "Mirror Proton", adapting only what macOS needs.

- **Wine patch** `patches/wine-cx/steamclient-native-image.patch` (also `patches/wine-upstream/`, so that the shared
  launcher works with both Wine bases): the loader behaviour above, written in the PE loader with
  `NtProtectVirtualMemory` and `NtFlushInstructionCache` instead of Proton's raw `mprotect` in a Unix call. Gluon has no
  need for a Unix call here, and going through Wine's own protection bookkeeping keeps the pages' protection right
  afterwards (the text goes back to its original protection). Where Gluon departs from Proton:
  - Valve's code never runs, in either bitness. Both images are loaded with `DONT_RESOLVE_DLL_REFERENCES`, which also
    keeps Wine from calling the entry point, so the `tier0_s64`/`vstdlib_s64` redirect, Proton's jump over the entry
    point and a loader flag for "do not call the entry point" are not needed. The header keeps the file's `ImageBase` in
    both.
  - Every step that can fail (loading `lsteamclient.dll`, changing a page's protection, reading the file) fails the
    load of the module, as a failed import does. A game never gets Valve's image behind a successful `LoadLibrary`
    with `lsteamclient` missing.
  - A Wine builtin that happens to carry the name (a renamed `lsteamclient` copy in a prefix from before this ADR) is
    not treated as Valve's image.
  - Not carried over: `PROTON_DISABLE_LSTEAMCLIENT`, `gameoverlayrenderer` handling (Gluon's overlay is the macOS one,
    [0027](0027-own-overlay-shim.md)) and `WINESTEAMNOEXEC` with its fault handler (for systems that forbid writable
    code).

  Valve's licence for the Wine source is LGPL-2.1-or-later, the same as Gluon's Wine base, and the patch is published
  in this repository.
- **Valve's files.** `LegacyCompat.files` (the one list) now also holds `steamclient.dll` and `steamclient64.dll`, taken
  from the zip's root (the `legacycompat/` entries are links to them) and kept, like `Steam.dll`, in Gluon's app-support
  folder. Their place is the prefix's Steam folder (`PrefixSetup.steamFolder`, `C:\Program Files (x86)\Steam`, the one
  definition of that path): `PrefixSetup.placeSteamClients` makes the folder hold exactly the fetched DLLs on every
  start, next to `installDlls` and by the same rule: it always copies. A rule that skips an "unchanged" file has to
  trust a size and a time that a changed file can share, and a copy of two files is cheap. A DLL that setup no longer
  holds is removed from the prefix, so the prefix never keeps what the fetch dropped. The prefix is Gluon's own, so
  nothing is recorded and Uninstall Gluon needs no extra step. `Steam.dll` stays at the library root with its hashed
  record (`LegacyCompat.place`).
- **Registry.** `gluon_bridge.exe` is the only writer of `ActiveProcess`: it already rewrote `pid`, `ActiveUser`,
  `SteamClientDll`, `SteamClientDll64` and `Universe` at every start, so the launcher's
  `SteamRegistry.ensureActiveProcess` duplicated it and is removed. The launcher decides which DLLs the two values name
  (`ActiveProcessDlls`): Valve's `steamclient.dll` and `steamclient64.dll` in the prefix's Steam folder, like Proton's
  `wine.inf`, each one when `placeSteamClients` left it there, else that bitness's `lsteamclient.dll` in `system32` or
  `syswow64`, so games that do not check the DLL keep working, as
  [0039](0039-valve-legacycompat-files-fetched-from-valve.md) promises for offline setups. It hands the two Windows
  paths to the bridge in `GLUON_STEAM_CLIENT_DLL` and `GLUON_STEAM_CLIENT_DLL64`, like it hands over the overlay loader;
  the bridge writes them as they are and knows no path of its own.
- **Removed, because Proton has no equivalent and they now do harm.** The `steamclient.dll` and `steamclient64.dll`
  copies of `lsteamclient.dll` in `lib/wine` and in the prefix, the `steamclient=b` and `steamclient64=b` overrides (a
  builtin override makes Wine refuse the native file) and the `steamclient64.so` link (nothing is loaded under that
  name any more). `lsteamclient=b` stays: `lsteamclient.dll` is still the builtin the loader loads.
- **lsteamclient patch `0001-macos-steamclient64-lookup-and-vtable.patch` is dropped.** It looked for
  `steamclient64.dll` and returned vtables directly on 64-bit because the module of that name was `lsteamclient` itself.
  With the native image the allocator is Proton's: it finds `steamclient.dll` for 32-bit games and no module for 64-bit
  ones, which then use the heap, as on Linux. The other patches keep their numbers.

### Consequences

- Good: SteamStub and any DRM that opens the Steam client DLL get Valve's real file; Mafia II's pointer into the image
  works; the allocator corruption is gone; Gluon's loader behaviour is Proton's, so Proton fixes can be compared.
- Good: one fewer Gluon-specific lsteamclient patch and no renamed copies of `lsteamclient`.
- Bad: another Wine patch (about 130 lines in `ntdll/loader.c`) to rebase onto each new Wine base.
- Bad: setup must have fetched Valve's files for the DRM case, and each prefix holds a copy of them. Without them games
  start as before, with `lsteamclient` named directly.

## More Information

[0014](0014-prefix-profile-layout-and-steam-registry-keys.md) (registry keys),
[0026](0026-own-lsteamclient-patches.md) (patch list), [0033](0033-lsteamclient-redistribution-and-licensing.md) (what is
distributed: no `steamclient*.dll` copies now), [0039](0039-valve-legacycompat-files-fetched-from-valve.md) (the fetch).
Proton `proton` script (steam files copy), Valve's Wine `dlls/ntdll/loader.c` and `dlls/ntdll/unix/loader.c`.
