# lsteamclient patches

Gluon builds Proton's `lsteamclient` (the bridge between a Windows game's Steamworks calls and the macOS
`steamclient.dylib`) at the commit pinned in `sbom.cdx.json`, with these patches applied in order by
`scripts/prepare-lsteamclient.sh` (`patch --fuzz=0`, so a patch that no longer fits fails loudly). Each patch changes
one behavior; its header says what and why. The behaviors and the measurements behind them are in
[docs/STEAM-INTEGRATION-SPEC.md](../../docs/STEAM-INTEGRATION-SPEC.md#lsteamclient); the decision to keep our own
series is [ADR 0026](../../docs/adr/0026-own-lsteamclient-patches.md).

## Rebasing onto a new Proton commit

1. Update the `proton-lsteamclient` commit and checksum through `scripts/deps.sh`.
2. Run `./scripts/prepare-lsteamclient.sh`. Patches that still apply need nothing.
3. For a patch that fails, apply it to the new tree by hand (`patch -p1 --merge` helps), check the result still does
   what the header says, and regenerate the patch with `diff -ruN a/ b/` from the original and the edited tree.
4. Rebuild (`./scripts/build.sh`) and validate a game through Steam.

Upstream may make a patch unnecessary (for example by wrapping a newer interface); drop it then, and its row in the
spec.

## 0008: SteamNetworkingSocketsSerialized005

Proton's sources contain generated files (`steamclient_generated.*`, `unixlib_generated.*`, `unix_private_generated.h`,
the `cppI...cpp` wrappers and the `winI...c` vtables), produced by Proton's own Python generator from the Steamworks
SDK headers. The SDK Proton ships has no header for version 005 of this interface, so the generator cannot produce it.
Gluon does not run Python, so 0008 is written in the generator's own pattern instead:

- every block Proton generated for `SteamNetworkingSocketsSerialized003` is copied with `003` renamed to `005`, in each
  generated file and in `Makefile.in`;
- the three methods 005 adds (measured on the macOS `steamclient.dylib`, see the spec) are appended in the same pattern
  as the 003 methods: a parameter struct, a 64-bit and a WoW64 unix thunk, a `winI...` method with its `thiscall`
  wrapper, and a vtable slot.

To rebase it, repeat those two steps against the new commit's 003 blocks. When Proton starts wrapping 005 itself,
delete the patch.
