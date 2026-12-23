# 0058 — The Steam build is identified by steamclient.dylib, and code-visible values are read from the code

- Status: Proposed; amended by [0075](0075-try-the-newest-tested-steam-build-on-any-steam.md)
- Date: 2026-12-17

## Context and Problem Statement

The enabler chose its anchor file by the build id in `Steam.AppBundle/Steam/Contents/MacOS/package/
steam_client_osx.manifest` ([0028](0028-own-enabler.md), [0035](0035-steam-build-data-and-repository-checks.md)). Steam
then started installing a different package variant (`macos-signed-2`), whose manifest has another name. The old
manifest stayed behind with the previous build id, so the enabler loaded the previous build's anchor file for a new
`steamclient.dylib`. Four features still worked because their locators found the code, `ceg_extract` failed because a
job object had shrunk by 8 bytes, and the compatibility tool entries had grown by 8 bytes, which the enabler would
have read at the old offsets. The name and layout of Steam's package files are Valve's to change.

Most of the numbers in an anchor file are also visible in the instructions the locators already find: the field a
function loads, the stride a loop adds, the field a validator names next to its offset. Today the locator checks the
file's number against the instruction, so a moved field breaks a feature until someone edits the file by hand.

## Considered Options

- Read the build id from the manifest of the package variant Steam selected
- Identify the build by the `LC_UUID` of the arm64 `steamclient.dylib` that Steam loads
- Keep reading `steam_client_osx.manifest`

## Decision Outcome

Chosen option: "Identify the build by the `LC_UUID` of the arm64 `steamclient.dylib`", because the anchor file
describes one binary and the linker derives the UUID from that binary's content; nothing Valve names or moves can make
the enabler apply a file to a binary it was not validated on.

1. **Each anchor file records the UUID of the arm64 `steamclient.dylib` it was validated on** (`steamclient_uuid`,
   schema 3, in the upper-case form `dwarfdump --uuid` prints). The enabler reads that UUID from the headers of
   `Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib` at start and loads the anchor file whose UUID matches; two
   matching files are an error. Before hooking, it compares the image dyld mapped with the file's UUID again, and on a
   mismatch refuses every `steamclient.dylib` feature with `steamclient.dylib differs from its anchor file`. The build
   id is only the file's label, used in the file name, the status lines' `steam_build` and the app's notice; it is
   `unknown` when no file matches. No Steam manifest is read and the `GLUON_ENABLER_STEAM_BUILD` override does not
   exist; `GLUON_ENABLER_ANCHORS_DIR` pointed at another folder simulates a build with no anchor file. This amends 0028
   and item 1 of 0035, which keyed the file by the manifest's build id.
2. **A value that an instruction shows is read from the instruction, not from the anchor file.** These are the
   compatibility manager's enabled-flag offset; the tool vector and mapping map offsets and the layout of a tool entry
   (stride, name and display name offsets), read from Steam's validator that names `sName` and `sDisplayName` next to
   them and from the loop that steps the element address; and the `ceg_extract` job's path, app id, GUID and flags
   offsets. The anchor file keeps the strings and scan windows that find each function, the constants that identify an
   instruction, the values it checks against numbers in the file (the `compat_webui` message plumbing,
   `terminate_fallback`, `ceg_servicecall`) and the values no instruction shows (`unverified_layout`). A locator that
   reads a value also checks it against the other evidence it has, and fails when the evidence is missing, ambiguous
   or disagrees. `anchor_probe` prints these values as "read from the code";
   [anchor-maintenance.md](../../.agents/skills/steam-enabler/references/anchor-maintenance.md) says what to do with each group.

Not decided here: running the features whose values are all read from the code on a build that has no anchor file,
and delivering anchor files without a Gluon release (both are listed in [STATUS.md](../STATUS.md)).

### Consequences

- Good: an anchor file can no longer be applied to another build, whatever Steam names its files.
- Good: a field that moves between builds is followed without editing the anchor file.
- Bad: a new build still needs a new anchor file, now carrying its UUID, before the binary hooks install.
- Neutral: an anchor file for a build whose binary is no longer available cannot get a UUID; such files are removed.
