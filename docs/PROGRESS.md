# Progress

## Current state
Active milestone: M3 done (`libgluon_enabler.dylib`, `lsteamclient.dll` i386/x86_64, `lsteamclient.so` x86_64, `launcher/gluon`, `manifests/*.vdf`, and `scripts/install-steam.sh` built and staged; `./scripts/build.sh` exits 0). Next is M4 (`scripts/smoke.sh` + final docs).

## Next step
Run `./scripts/smoke.sh`, finalize `docs/STATUS.md` and `docs/PROGRESS.md`, and commit M4/M5.

## Open decisions / blockers
- `steam-shim` (`steam.exe`) skipped under mingw-w64 GCC 16 `<cwchar>` vs Wine `include/msvcrt` (recorded in `docs/STATUS.md`).
- KosmicKrisp Mesa driver (`01afe442d9186433a7a60d0527ad0ae8209f58eb`) not staged yet (`llvm`, `libclc`, `spirv-tools` are installed; Wine needs `Vulkan-Loader` + `arm64ec`/FEX alignment in M7).

## Log
- 2026-11-29 — Antigravity — M3: built universal `libgluon_enabler.dylib`, `lsteamclient` (i386/x86_64 PE + x86_64 Unix), `gluon` launcher, `compatibilitytool.vdf`/`toolmanifest.vdf` ("Gluon"), and consent-gated `scripts/install-steam.sh`. `./scripts/build.sh` exits 0.
- 2026-11-29 — Antigravity — M2: staged DXMT v0.80, DXVK v3.2, vkd3d-proton v3.1; added `scripts/import-gptk.sh` (`--open` support) and mingw-w64 offscreen samples (`d3d9`, `d3d11`, `d3d12`). Verified `D3D11 via DXMT` passes on `Apple M5 (vendor 0x106b)`. Commit: `75141da`.
- 2026-11-29 — Antigravity — M1: Wine 11.0 built for `x86_64-apple-darwin` (`--enable-archs=i386,x86_64`) into `dist/gluon/`; `wine cmd /c ver` passed (`Microsoft Windows 10.0.19045`). Commit: `066e559`.
- 2026-11-29 — Antigravity — M0: architecture, licenses, agent files, `deps.lock`, `.gitignore`, GPL-3.0-or-later license. Commit: `8d56ddc`.
