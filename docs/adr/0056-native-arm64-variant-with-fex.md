# 0056 — Native arm64 Wine variant with ARM64EC and FEX

- Status: Proposed
- Date: 2026-12-14

## Context and Problem Statement

[0005](0005-rosetta-2-for-x86-translation.md) runs Wine and games as x86_64 under Rosetta 2 and kept FEX as a future
option. Some games need x86 behavior Rosetta 2 does not provide: the DRM of Sniper Elite 4 (312660) sets hardware
breakpoints in the x86 debug registers (`Dr0`-`Dr7`, `Dr6` status, `EFLAGS.RF`), and the game exits under Rosetta.
An emulator that runs inside Wine can implement those registers as Windows does, without changing the game or its DRM.

## Considered Options

- Stay on Rosetta 2 only
- A second Wine variant: WineHQ Wine built for ARM64EC, aarch64 and i386, with FEX as the x86 emulator inside it
- Replace the Rosetta variant with the ARM64EC one

## Decision Outcome

Chosen option: "A second Wine variant", because it is the only option that runs Sniper Elite 4, and the games verified
on Rosetta 2 (D3D12 through D3DMetal above all) cannot move to it yet. How the user picks a variant per game is
[0057](0057-downloaded-runtimes-and-per-game-variant.md).

- The `arm64` variant is WineHQ Wine (`patches/wine-arm64`) with FEX-darwin, a macOS port of FEX-Emu
  (`patches/fex`), loaded as `libarm64ecfex.dll` for 64-bit code and `libwow64fex.dll` for 32-bit code. Wine itself,
  DXMT's Unix side and the overlay run natively on Apple Silicon.
- Wine is built with llvm-mingw: Apple Clang's ARM64EC varargs exit thunks are wrong and break `secur32`'s TLS.
- `wine.app` (bundle id `io.github.douglasjunior.gluon.wine`) is Developer ID signed with the hardened runtime and a
  provisioning profile granting `com.apple.developer.cross-architecture-support`, which FEX needs for 4 KB pages.
  Ad hoc signed, the game exits seconds after launch; a fork without the profile can build but not run games.
- The variant needs macOS 26: Wine starts `wine.app` in that 4 KB page mode with `posix_spawnattr_set_4k_page_size_np`,
  which macOS 26 introduced. It is built against the macOS 26 SDK with that deployment target; `cx` keeps macOS 15.
- D3DMetal is unavailable: Apple's framework is x86_64 only. D3D9 goes to wined3d and D3D10/11 to DXMT; D3D12 has no
  backend yet (vkd3d-proton on a native Vulkan driver is the expected route).
- The upstream Wine 11 variant is removed: `arm64` is the WineHQ-based variant.

### Consequences

- Good: Sniper Elite 4 runs from Steam through its own launcher with the overlay, without Rosetta.
- Good: `smoke.sh` checks the debug registers with `tests/samples/debug_registers_test.c`.
- Bad: two Wine bases and an emulator fork to rebase; signed builds need the provisioning profile.
- Bad: no D3D12 and no D3DMetal on `arm64`; FEX's cost against Rosetta 2 is not measured beyond Sniper Elite 4.
- Bad: a Mac on macOS 15 cannot use `arm64`, so a game that needs it (Sniper Elite 4) does not run there.

## More Information

- FEX-darwin: <https://github.com/dbc-hbin/FEX-darwin> (MIT), on FEX-Emu <https://github.com/FEX-Emu/FEX> (MIT).
- Amends [0005](0005-rosetta-2-for-x86-translation.md): Rosetta 2 is one of two variants. Amends
  [0009](0009-codeweavers-lgpl-wine-as-wine-base.md): the dev-only upstream Wine 11 variant is gone.
