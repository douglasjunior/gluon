# Progress

## Current state
Active milestone: M2 done (`D3D11 via DXMT` verified on `Apple M5 (vendor 0x106b)`, feature level `0xb000`, pixel `51 153 204 255`; DXVK v3.2 and vkd3d-proton v3.1 staged; `scripts/import-gptk.sh` and `tests/samples/` ready). Next is M3 (`lsteamclient`, `steam-shim`, enabler, launcher, manifests).

## Next step
Build `lsteamclient` and `steam-shim` against `build/wine` via `scripts/build-steam.sh`, verify `./scripts/build.sh` exits 0, and commit M3.

## Open decisions / blockers
- KosmicKrisp Mesa driver has no prebuilt release in `procrastinine/maclauncher-kosmickrisp`; building from source requires `llvm`, `libclc`, `spirv-tools` (recorded in `docs/STATUS.md`).

## Log
- 2026-11-29 — Antigravity — M2: staged DXMT v0.80, DXVK v3.2, vkd3d-proton v3.1; added `scripts/import-gptk.sh` (`--open` support) and mingw-w64 offscreen samples (`d3d9`, `d3d11`, `d3d12`). Verified `D3D11 via DXMT` passes on `Apple M5 (vendor 0x106b)`. Recorded M6 (Guided Setup Wizard) in `BRIEF.md`.
- 2026-11-29 — Antigravity — M1: Wine 11.0 built for `x86_64-apple-darwin` (`--enable-archs=i386,x86_64`) into `dist/gluon/`; `wine cmd /c ver` passed (`Microsoft Windows 10.0.19045`). Added Conventional Commits rule to `AGENTS.md`. Commit: `066e559`.
- 2026-11-29 — Antigravity — M0: architecture, licenses, agent files, `deps.lock`, `.gitignore`, GPL-3.0-or-later license. Commit: `8d56ddc`.
