# 0055 — Run Steam's CEG steps for Windows games the way Steam for Linux does

- Status: Proposed
- Date: 2026-12-13

## Context and Problem Statement

A Steam CEG (Custom Executable Generation) game ships an executable with holes that Steam fills, at launch, with a
binary Valve builds for the user's license. Just Cause 2 (app 8190) under Gluon crashes on its first instructions
(`Unhandled privileged instruction at 0x449000`) because its `JustCause2.exe` keeps those holes. Steam for Linux has
supported CEG for games run through a compatibility tool (Proton) since October 2021; Proton itself has no CEG code.
Measured in the Steam clients of build 1794536281 (macOS `steamclient.dylib` and `steamservice.dylib`, Linux
`steamclient.so` and `steamservice.so` of package `bins_ubuntu12`), and through Steam with Just Cause 2 and Sniper
Elite V2 (app 63380):

1. **GUIDs.** Steam's `CClientDRMDownloadJob` first reads three DRM GUIDs from the executable. Steam for Linux runs
   `<compatibility tool command> <steam>/legacycompat/steamservice.exe /extractguids <exe>` and reads them from
   `<exe>.guids`. In the macOS client that step is a stub that only logs `ExtractDRMGuids failed`, so the job ends
   without asking Valve for anything.
2. **Request flags.** The job's constructor gives the request download flags `0x8c` when `Plat_IsSteamOS()` (the
   compatibility-tool case) and `0xa` otherwise. With `0xa` and the GUIDs, Valve answers `RemoteCallFailed` (55); with
   `0x8c` it answers `Pending` (22) and continues.
3. **Service call.** While the request is pending, Valve's server sends a service module (a Windows DLL) and asks Steam
   to call a function in it (`IssueClientServiceCall`). `CWorkItemFunctionCall::ThreadProcess` in `steamservice` runs
   such a call through `CClientModuleManagerBase::CallFunction`, or, when the call is flagged for the compatibility
   tool, through a separate path. In `steamservice.so` that path writes the module to
   `legacycompat/servicecall_<crc>.dll` and the input to `servicecall_<call>.in`, runs
   `steamservice.exe /runfunc <crc> <function> <call> <capacity>` under the compatibility tool and returns the bytes
   of `servicecall_<call>.out`. In `steamservice.dylib` it is a function that returns 0, which Steam asserts on, so
   the server never gets its result. `CallFunction` itself only loads Mach-O modules.
4. **Wine.** Under Gluon the module then runs for longer than Steam waits (about 105 s): it opens the Steam install
   folder (from `HKLM\Software\Valve\Steam\InstallPath`, `Z:\…\Steam` in Gluon's prefix,
   [0014](0014-prefix-profile-layout-and-steam-registry-keys.md)) and reopens it by file id relative to `Z:\`. Wine
   resolves a file id by searching every directory below the root handle, and below `Z:\` that is the whole disk. In a
   Proton prefix the Steam folder is `C:\Program Files (x86)\Steam`, so the same search covers only `drive_c`.

`steamservice.exe` is Valve's Windows Steam service, in the `legacycompat` folder of `bins_misc_ubuntu12`, the package
Gluon already fetches from Valve ([0039](0039-valve-legacycompat-files-fetched-from-valve.md)). Its `/extractguids`
and `/runfunc` modes are the ones the Linux client calls.

## Considered Options

- Leave CEG games unsupported.
- Fill the holes, compute GUIDs or skip a check in the client or the game. Rejected: that emulates or bypasses the
  protection.
- Restore, in the macOS client, the steps Steam for Linux runs for a compatibility tool, with Valve's own
  `steamservice.exe`, and fix the Wine behavior that makes the service module time out.
- Point `InstallPath`, `SteamPath` and `SteamExe` at `C:\Program Files (x86)\Steam`, with `SteamService.exe` copied
  there as `steam.exe`, as Proton's layout does, instead of fixing Wine. Not chosen: Gluon writes the macOS Steam
  folder there on purpose (`SteamRegistry`: Hogwarts Legacy's Denuvo layer reads it; [0014](0014-prefix-profile-layout-and-steam-registry-keys.md)
  only needs the value to exist), so the change would alter what every game reads, unvalidated, while the slow
  search stays for any program that opens a file by id below `Z:\`, where Gluon puts every Steam library and game.
  The Wine patch removes the cause for all of them and keeps the layout. `steamservice.exe` logs `Failed to find Steam
  executable` without `steam.exe` in `%ProgramFiles(x86)%\Steam` and goes on; the extraction works without it.

## Decision Outcome

Chosen option: "Restore the Linux steps and fix Wine", because each step is Valve's code doing what it does on Linux:
Valve's server decides whether the user may have the binary and builds it, Valve's module and `steamservice.exe` do
the client's part, and Steam writes the executable.

- **`ceg_extract`** (enabler, `steamclient.dylib`) hooks the GUID stub. It runs `<Gluon runtime>/gluon run <app
  support>/legacycompat/SteamService.exe /extractguids <exe>` in the game's prefix, writes the GUIDs into the job and
  gives the job the compatibility-tool flags. On any failure it calls Steam's stub, so the job ends as without Gluon.
- **`ceg_servicecall`** (enabler, `steamservice.dylib`, which `steamclient.dylib` loads into `steam_osx`) hooks
  `AddModule`, `CallFunction` and `ThreadProcess`. A call flagged for the compatibility tool goes to `CallFunction`
  instead of the stub. A Windows module (`MZ`) is written where `steamservice.exe` loads it, and calls into it run
  `SteamService.exe /runfunc` the way Steam for Linux does, from the app-support folder (the exe opens
  `legacycompat\servicecall_*` relative to its working folder), in the prefix of the game whose job runs. A missing
  module gets Steam's own "not loaded" result, so the server sends it. Every other module keeps Steam's path.
- Both features run `steamservice.exe` through one runner with the variables a compatibility-tool launch of the game
  has (`SteamAppId`, `SteamGameId`, `STEAM_COMPAT_DATA_PATH`, `STEAM_COMPAT_INSTALL_PATH`). Every location and offset
  is in the anchor file and confirmed by an instruction (`anchor_probe` checks both libraries); Steam for Linux's
  failure result (13) is the one value under `unverified_layout`.
- **Wine** (`patches/wine-cx/file-id-fsgetpath.patch`): on macOS, ntdll resolves a file id with `fsgetpath()`. On a
  volume that supports it the answer is final: found when the path lies below the root and `fstatat()` confirms the
  same device and inode, not found otherwise, as the search could only look below the root. The search remains for
  volumes without `fsgetpath()`. It must not walk `Z:\` on the Mac's own volume: besides taking minutes, it enters
  private folders such as `~/Desktop`, and macOS then asks the user to let Steam.app access them (seen during the
  measurements before the patch).
- **Valve's file.** `SteamService.exe` joins `LegacyCompat.files` with a new home, `appSupport`: fetched and verified
  with the rest of the package, kept in Gluon's folder, never copied into a library or a prefix.

### Consequences

- Good: CEG games get the executable Valve builds for the user, as on Linux, with no change to Steam's files.
- Good: the Wine fix also speeds up any program that opens files by id below `Z:\`.
- Bad: two more enabler features with locations to verify on each Steam build, one of them in a second Steam library.
- Bad: a CEG game's first launch waits for Wine runs of `steamservice.exe`; Steam skips the job once the executable is
  processed.

## More Information

[0028](0028-own-enabler.md) (the enabler; amended: two features beyond the six),
[0039](0039-valve-legacycompat-files-fetched-from-valve.md) (Valve's legacycompat files; amended: one more file),
[STEAM-INTEGRATION-SPEC.md](../STEAM-INTEGRATION-SPEC.md#ceg-custom-executable-generation). The approach is Steam for
Linux's CEG support for compatibility tools (Steam Client Beta, October 2021) and Proton's prefix layout
(`legacycompat` files, `C:\Program Files (x86)\Steam`).
