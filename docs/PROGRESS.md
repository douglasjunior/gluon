# Progress

## Current state
Active milestone: M1 done (Wine 11.0 x86_64 built into `dist/gluon/` and verified with `wine cmd /c ver`). Next is M2 verification (DXMT D3D11 + graphics staging) and M3 (`lsteamclient` / `steam-shim`).

## Next step
Stage DXMT/DXVK/vkd3d-proton with `winemetal.so` rpath fix, verify `D3D11 via DXMT` passes offscreen readback, and commit M2.

## Open decisions / blockers
- KosmicKrisp Mesa driver has no prebuilt release in `procrastinine/maclauncher-kosmickrisp`; building from source requires `llvm`, `libclc`, `spirv-tools` (not yet requested from user).

## Log
- 2026-11-29 — Antigravity — M1: Wine 11.0 built for `x86_64-apple-darwin` (`--enable-archs=i386,x86_64`) into `dist/gluon/`; `wine cmd /c ver` passed (`Microsoft Windows 10.0.19045`). Added Conventional Commits rule to `AGENTS.md`.
- 2026-11-29 — Antigravity — M0: architecture, licenses, agent files, `deps.lock`, `.gitignore`, GPL-3.0-or-later license. Commit: `8d56ddc`.
