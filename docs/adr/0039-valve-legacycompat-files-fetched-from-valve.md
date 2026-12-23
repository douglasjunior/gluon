# 0039 — Valve's legacycompat files are fetched from Valve onto the user's Mac

- Status: Amended by [0040](0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md), [0055](0055-run-steams-ceg-steps-like-steam-for-linux.md), [0072](0072-run-steams-install-script-evaluator-from-gluons-copy.md)
- Date: 2026-12-11

## Context and Problem Statement

Games wrapped in the original SteamStub DRM (their executable has a `.bind` section; BioShock, app 7670) load Valve's
Windows `Steam.dll` at start-up and stop with "Steam Error: Application load error (0x02)" (`ERROR_FILE_NOT_FOUND`)
when they cannot find it. A `+file,+reg,+loaddll` trace shows the game opening `Steam.dll` in its own folder and in
every parent folder up to `Z:\`, never reading the registry and never searching anywhere else, then exiting before it
loads any Steam client DLL.

Validated through Steam on BioShock: with `Steam.dll` only in the prefix's `C:\Program Files (x86)\Steam\` the error
stays, and a `+file` trace shows the stub walking from the executable's folder up to `Z:\` (`Release\`, `Builds\`,
`Bioshock\`, `common\`, `steamapps\`, the library root, and on) and never looking in `C:\` or the registry. With the
same file next to `bioshock.exe` the stub loads it, then loads `C:\windows\syswow64\lsteamclient.dll`, and the game
starts. So the file is right and sufficient; only its place matters.

Proton gets the file from the Steam client: on Linux the client fills `<steam root>/legacycompat/` and Proton's
`proton` script copies `Steam.dll`, `steamclient.dll`, `steamclient64.dll`, `GameOverlayRenderer64.dll` and
`SteamService.exe` (as `steam.exe`) from there into `C:\Program Files (x86)\Steam\` of the prefix. The macOS Steam
client has no such folder content: `Steam.AppBundle/Steam/Contents/MacOS/legacycompat` is empty and none of the macOS
client packages (`bins_osx`, `bins_client_osx`, `bins_misc_osx`, `steam_osx`) contains a Windows file. Gluon must not
redistribute Valve's files ([LICENSES.md](../LICENSES.md)), so the files cannot ship in the DMG or the runtime.

Facts from Valve's public client CDN (`https://client-update.steamstatic.com/`), checked on 2026-12-11:

- The Linux client manifest `steam_client_ubuntu12` (KeyValues text, version 1792618285) lists the package
  `bins_misc_ubuntu12`: file `bins_misc_ubuntu12.zip.f8ced8ce928c1195f7176b442c2a8f8a731d3a2a`, 29388966 bytes,
  `sha2` `81cead844fbd7bc88ad089d26503fd6871c298d89e26a38bf90cacf855ff66e4`. The SHA-256 of the downloaded zip equals
  that `sha2`.
- The zip holds `legacycompat/Steam.dll` (385312 bytes, SHA-256
  `b2000e57123e99bbbe26aaec40cfaf09a4df93959c5148f0db571ed2e3401102`, a 32-bit build dated 2018), `SteamService.exe`
  and `iscriptevaluator.exe`, plus symlink entries `legacycompat\steamclient.dll`, `steamclient64.dll` and
  `GameOverlayRenderer64.dll` pointing one folder up, where the package also holds Valve's Windows `steamclient.dll`,
  `steamclient64.dll` and `GameOverlayRenderer64.dll`. This is how Linux Steam fills `legacycompat/`.
- The Windows client manifest (`steam_client_win32`) ships the Windows client in much larger packages (`bins_win32`
  is 59 MB); the macOS manifest has no Windows file.
- `Steam.dll` itself reads `HKCU\Software\Valve\Steam\ActiveProcess\SteamClientDll` (which the bridge sets to
  Gluon's `lsteamclient`), `Software\Valve\Steam` `InstallPath`, and names `steamclient.dll` and `steam.exe` as
  fallbacks.

## Considered Options

- Ship the files in the DMG or the prebuilt runtime. Rejected: redistribution of Valve's proprietary files.
- Copy them from the user's Steam folder. Rejected: the macOS client never has them.
- Copy it into each prefix, as Proton does. Rejected after validation: SteamStub never looks there.
- Ask the user to find and import them, as for the Game Porting Toolkit
  ([0032](0032-gptk-import-only-no-redistribution.md)). Rejected: unlike GPTK there is no account-gated download; Valve
  serves the package publicly and the manifest gives a checksum, so the machine can fetch it unattended.
- Fetch the package from Valve's CDN onto the user's Mac, verified against Valve's manifest, kept in Gluon's folder, and
  placed by the launcher at the root of the game's Steam library.

## Decision Outcome

Chosen option: "Fetch from Valve onto the user's Mac".

- **Who fetches.** The setup side, never the launcher: `LegacyCompatFetcher` in `GluonCore`. Gluon.app runs it as the
  first install step ("Get Steam's compatibility files"); `gluon-setup fetch-legacycompat` (and
  `scripts/fetch-legacycompat.sh`) runs it alone. The launcher does no network access, so a game start never waits on
  or fails because of the network.
- **What is fetched.** The manifest `steam_client_ubuntu12`, then the `bins_misc_ubuntu12` package it names, from
  `https://client-update.steamstatic.com/`. The Linux manifest is the one Valve's own client uses to fill
  `legacycompat/`. Only `legacycompat/Steam.dll` is extracted (`LegacyCompat.files` is the one list). The other
  members are not needed: `steamclient*.dll` are Gluon's `lsteamclient` (already in `system32` and `syswow64`),
  `GameOverlayRenderer64.dll` belongs to Valve's Windows overlay while the overlay here is the macOS one
  ([0027](0027-own-overlay-shim.md)), and `SteamService.exe` is a Windows service, not a client. A game that proves it
  needs another member adds it to that list.
- **Verification.** The zip's size and SHA-256 must equal the manifest's `size` and `sha2`; a mismatch deletes the
  download and fails the step. The manifest itself comes over HTTPS from Valve and is not otherwise signed.
- **Where it is stored.** In Gluon's own app-support folder (folders and record:
  [CONFIGURATION.md](../CONFIGURATION.md#valves-legacycompat-files)), not in Steam's folders: Steam owns them and may
  rewrite them, Gluon already owns `gptk/` and `anchors/` next to it, and Uninstall Gluon removes the folder with the
  rest of Gluon's data.
- **How the launcher uses it.** On every start, `PrefixSetup` puts each file of `LegacyCompat.files` at the root of
  the Steam library that holds the game, the folder that contains `steamapps`, derived from
  `STEAM_COMPAT_INSTALL_PATH` (`<library>/steamapps/common/<game>`; the default and extra libraries alike). That
  folder is an ancestor of every game in the library, which is where the stub's walk finds it, and it is the place
  Windows Steam keeps the file. Through `Ops`, so a dry run reports it. Nothing happens without a fetched file or
  outside a `steamapps/common` folder. Game folders are never touched, and nothing goes into the prefix (the
  prefix copy Proton makes does not help here). Placing the file is a convenience for the game, never a reason to stop
  the launch: a failure is reported as a `gluon:` notice and the game starts.
- **Why writing into a Steam library is acceptable, and how it is undone.** The library folders belong to Steam, so the
  rule is narrow: one Valve file, in the library root only, written when no file of that name exists there, or to
  update a file Gluon itself wrote and nobody changed. A file that is already there and not Gluon's is left alone.
  Every file written is recorded with a hash of what was written. Uninstall Gluon and Restore Steam remove exactly the
  recorded files that still hold that content, so neither a file Gluon did not write nor one the user replaced is
  removed; a file that could not be removed stays recorded and is reported. Steam does not delete unknown files in a
  library root.
- **Staying current.** Every run compares the manifest's `sha2` with the recorded one and fetches again only when it
  changed or a file is missing, so a repeated setup is one small request. A new Steam client changes the package
  rarely (its `Steam.dll` dates from 2018); a library's copy is refreshed on the next launch from it after the
  folder changes.
- **Offline.** The install step reports the failure in the log and goes on: Gluon works for every game that does not
  need the files, and the next setup run (or the CLI command) fetches them. The CLI command exits 1.

Licensing position: Gluon never contains, ships, mirrors or links Valve's files. The user's own Mac downloads Valve's
package from Valve's public CDN, the same package every Linux Steam client downloads, and the files stay on that Mac.
This is the same line as [0032](0032-gptk-import-only-no-redistribution.md) (the user obtains the vendor's files from
the vendor; the repository, the prebuilt runtime, `Gluon.app` and the DMG never hold them), with one difference: here
the app performs the download for the user instead of the user importing a file. The CDN layout is not a documented API;
if Valve changes it, the fetch fails with a message and everything else keeps working.

### Consequences

- Good: no Valve file in the repository, runtime or DMG; SteamStub games get the file Proton gets; one network step,
  outside the launcher.
- Good: the fetched set is one file, so there is little to keep current.
- Bad: a download of a whole package (tens of MB) for a file of a few hundred KB, because Valve's manifest only
  checksums whole packages.
- Bad: the first run of a SteamStub game needs the setup step to have succeeded once; offline setups report it only in
  the log.
- Bad: Gluon writes one file into a folder Steam owns, in each library it launches a game from, and a library that is
  read-only or on a volume that is gone cannot get it (the launch goes on without it).

## More Information

[0014](0014-prefix-profile-layout-and-steam-registry-keys.md) (prefix registry keys),
[0022](0022-setup-steps-native-in-swift.md), [0032](0032-gptk-import-only-no-redistribution.md),
[LICENSES.md](../LICENSES.md), Proton's `proton` script (`legacycompat` copy) at the commit pinned in `sbom.cdx.json`.
