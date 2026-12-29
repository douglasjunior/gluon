# 0079. Require a successful Wine boot before configuring a prefix

- **Status:** Proposed
- **Date:** 2026-12-28

## Context

A failed first Wine boot can leave files in the prefix. Steam Cloud can also populate the Windows profile before Wine
starts. With SIP disabled, Steam's inherited `DYLD_INSERT_LIBRARIES` can cause dyld to kill `/usr/bin/arch` when
`steamloader.dylib` lacks an arm64e slice. In issue 47, prefix setup continued after Wine failed and left a `dosdevices`
folder with only `s:`. Wine creates `drive_c`, `c:` and `z:` only when it creates that folder itself (`setup_config_dir`
in `dlls/ntdll/unix/server.c` in the CodeWeavers Wine source). Wine's `update_wineprefix` can report an installation
failure without changing the exit status. See the scratch prefix measurements in
[diagnoses.md](../../.agents/skills/game-compatibility/references/diagnoses.md#a-failed-wine-boot-leaves-the-game-unable-to-start-issue-47).

## Considered options

- Infer readiness from `drive_c` or Wine's `.update-timestamp`. Both can exist before first boot completes.
- Recreate an incomplete prefix. Its profile can already contain saves.
- Record a successful first boot and boot incomplete prefixes in place.

## Decision

Use the marker owned by `PrefixSlots` beside the variant marker. If it is absent, prepare the prefix in place. Remove
Wine's `.update-timestamp`, which Wine writes before it installs Windows and which can make it skip the install, and
create any missing parts of Wine's default drive layout when `dosdevices` already exists. Write the marker after
`wineboot -u` exits with status 0 and `drive_c/windows/system32/kernel32.dll` exists as a file. A failed check stops
setup before profile changes, DLL placement, Steam registry writes and program start. A program opened from Gluon.app
can finish booting the active prefix when it already has `drive_c` and belongs to the program's runtime. The reset
action can still find an incomplete prefix.

`EnvBuilder` removes inherited `DYLD_INSERT_LIBRARIES` before any Wine invocation. The overlay uses
`STEAM_DYLD_INSERT_LIBRARIES` and `GLUON_GAME_DYLD_INSERT_LIBRARIES` as described in
[ADR 0051](0051-load-the-overlay-in-the-game-process.md).

## Consequences

- Saves and drive mappings in an incomplete prefix stay in place.
- The first launch of an unmarked prefix waits for `wineboot -u`. Later launches skip it after success.
- A failed boot reports the exit status or missing installation file through the launcher's fatal path and leaves
  the prefix unmarked for the next launch.
