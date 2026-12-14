# 0056 — Experimental native arm64 variant with Wine ARM64EC and FEX

- Status: Proposed
- Date: 2026-12-14

## Context and Problem Statement

[0005](0005-rosetta-2-for-x86-translation.md) runs Wine and games as x86_64 under Rosetta 2 and kept FEX as a future
option. Some DRM checks need x86 behavior that Rosetta 2 does not provide: Denuvo v4 in Sniper Elite 4 (312660)
reads and sets the x86 debug registers (`Dr0`–`Dr7`, `Dr6` status, `EFLAGS.RF`), and the game exits under Rosetta.
An emulator that runs inside Wine can implement those registers the way Windows does. Nothing in the game or its DRM
is changed.

## Considered Options

- Stay on Rosetta 2 only
- An experimental arm64 variant: upstream Wine built for ARM64EC/aarch64/i386 with FEX-darwin as the x86 emulator
  (`libarm64ecfex.dll` for 64-bit, `libwow64fex.dll` for 32-bit WoW64), next to the Rosetta variants
- Replace the Rosetta variants with the arm64 variant

## Decision Outcome

Chosen option: "An experimental arm64 variant", because it is the only option that runs Sniper Elite 4, and it is
too new to replace the variant every other game is verified on.

- `./scripts/build.sh --wine=arm64` builds `dist/gluon-arm64`, registered in Steam as `gluon_proton_fex` (Steam ignores
  tool ids ending in `_arm64`). It is not shipped in `Gluon.app`.
- Wine is upstream WineHQ (`third_party/wine-arm64`, patches in `patches/wine-arm64`), built with llvm-mingw: Apple
  Clang's ARM64EC varargs exit thunks are wrong and break `secur32` TLS. FEX-darwin is pinned in `sbom.cdx.json` and
  patched from `patches/fex` (debug registers).
- `wine.app` must be Developer ID signed with the hardened runtime and a provisioning profile, for FEX's 4 KB page
  mode; `build.sh` requires `APPLE_TEAM_ID` (or `GLUON_SIGN_IDENTITY`) and `GLUON_PROVISIONING_PROFILE` for this
  variant.
- D3DMetal is unavailable: Apple's framework is x86_64 only. D3D10/11 go through DXMT; D3D12 has no backend yet (a
  native Vulkan driver for vkd3d-proton is the expected route).
- `scripts/stage-wine-addons.sh` replaces `stage-mono.sh` and stages the Wine Mono and Gecko each variant expects
  (Mono 11.3.0 for Wine 12); the decision of [0037](0037-ship-wine-mono.md) stands.

### Consequences

- Good: Sniper Elite 4 runs from Steam through its own launcher with the overlay; no Rosetta needed for this variant.
- Good: debug registers are tested by `tests/samples/debug_registers_test.c` in `smoke.sh`.
- Bad: a second Wine base (upstream 12.0-rc2) and an emulator fork to rebase; local builds need a Developer ID.
- Bad: no D3D12 and no D3DMetal on this variant; FEX performance per game is unmeasured beyond Sniper Elite 4.

## More Information

- FEX-darwin: <https://github.com/dbc-hbin/FEX-darwin> (MIT), built on FEX-Emu.
- The launcher-to-game handoff marks `gluon_bridge` as a system process, as Proton's `steam_helper` does.
- Amends [0005](0005-rosetta-2-for-x86-translation.md): FEX is now an experimental variant, Rosetta stays the default.
