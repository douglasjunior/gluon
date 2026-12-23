# 0055 — Run Steam's CEG steps for Windows games the way Steam for Linux does

- Status: Accepted
- Date: 2026-12-13

## Context and Problem Statement

A Steam CEG (Custom Executable Generation) game ships an executable with holes that Steam fills, at launch, with a
binary Valve builds for the user's license. Under Gluon, Just Cause 2 (app 8190) crashed on its first instructions
because its executable kept the holes. Steam for Linux has supported CEG for games run through a compatibility tool
(Proton) since October 2021; Proton itself has no CEG code.

Comparing the macOS and Linux Steam clients of build 1794536281 and measuring through Steam (the facts are in
[steam-client.md](../../.agents/skills/steam-enabler/references/steam-client.md#ceg-custom-executable-generation)), macOS Steam has the whole
CEG job but leaves out what Steam for Linux does for a compatibility tool: it reads no DRM GUIDs (Linux runs Valve's
`legacycompat/steamservice.exe /extractguids`), sends the request flags of a native launch, and does not run the
Windows service module Valve's server sends during the download (Linux runs `steamservice.exe /runfunc`). Once those
steps ran, the module outlived Steam's timeout under Gluon: it reopens the Steam install folder by file id, and Wine
resolved a file id by searching every directory below the root, which below `Z:\` (where Gluon's prefix points the
Steam folder, [0014](0014-prefix-profile-layout-and-steam-registry-keys.md)) is the whole disk. In a Proton prefix the
Steam folder is `C:\Program Files (x86)\Steam`, so the search is short there.

`steamservice.exe` is Valve's Windows Steam service from the `bins_misc_ubuntu12` package Gluon already fetches from
Valve ([0039](0039-valve-legacycompat-files-fetched-from-valve.md)).

## Considered Options

- Leave CEG games unsupported.
- Fill the holes, compute GUIDs or skip a check in the client or the game. Rejected: that emulates or bypasses the
  protection.
- Restore, in the macOS client, the steps Steam for Linux runs for a compatibility tool, with Valve's own
  `steamservice.exe`, and fix the Wine behavior that makes the service module time out.
- Point `InstallPath`, `SteamPath` and `SteamExe` at `C:\Program Files (x86)\Steam`, with `SteamService.exe` copied
  there as `steam.exe`, as Proton's layout does, instead of fixing Wine. Not chosen: Gluon writes the macOS Steam
  folder there on purpose (`SteamRegistry`: Hogwarts Legacy's Denuvo layer reads it; 0014 only needs the value to
  exist), so the change would alter what every game reads, unvalidated, while the slow search stays for any program
  that opens a file by id below `Z:\`, where Gluon puts every Steam library and game. `steamservice.exe` logs
  `Failed to find Steam executable` without `steam.exe` there and goes on.

## Decision Outcome

Chosen option: "Restore the Linux steps and fix Wine", because each step is Valve's code doing what it does on Linux:
Valve's server decides whether the user may have the binary and builds it, Valve's module and `steamservice.exe` do
the client's part, and Steam writes the executable.

- Two enabler features: `ceg_extract` in `steamclient.dylib` (the GUIDs and the compatibility-tool request flags) and
  `ceg_servicecall` in `steamservice.dylib` (service calls into Windows modules). Both run `steamservice.exe` through
  Gluon's launcher (`gluon run`) in the game's prefix, as Steam for Linux runs it through Proton. On any failure they
  leave Steam's own behavior, so the job ends as it did without Gluon. Every location and offset is in the anchor
  file and confirmed by an instruction.
- A Wine patch makes ntdll resolve file ids with `fsgetpath()` on macOS. On a volume that supports it the answer is
  final; Wine's tree search remains only for volumes without it. Besides taking minutes, the search below `Z:\`
  enters private folders such as `~/Desktop`, and macOS then asks the user to let Steam.app access them (seen during
  the measurements before the patch).
- `SteamService.exe` joins the files setup fetches from Valve, kept in Gluon's app-support folder only.

### Consequences

- Good: CEG games get the executable Valve builds for the user, as on Linux, with no change to Steam's files.
- Good: the Wine fix also speeds up any program that opens files by id below `Z:\`.
- Bad: two more enabler features with locations to verify on each Steam build, one of them in a second Steam library.
- Bad: a CEG game's first launch waits for Wine runs of `steamservice.exe`; Steam skips the job once the executable is
  processed.
- Bad: service calls name no game, so they run in the prefix of the last game whose CEG job started; two CEG jobs at
  once (two games launched together) could run a call in the other game's prefix.
- Bad: the runs always use Gluon's default runtime (the `gluon_proton` tool), also for a game mapped to "Gluon
  (Wine 11)", whose prefix is then opened by the default Wine; that combination is untested.

## More Information

[0028](0028-own-enabler.md) (the enabler; amended: two features beyond the six),
[0039](0039-valve-legacycompat-files-fetched-from-valve.md) (Valve's legacycompat files; amended: one more file),
`patches/wine-cx/file-id-fsgetpath.patch`. The approach is Steam for Linux's CEG support for compatibility tools
(Steam Client Beta, October 2021) and Proton's prefix layout (`legacycompat` files, `C:\Program Files (x86)\Steam`).
