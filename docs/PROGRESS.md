# Progress

## Current state
Active milestone: M0–M4 complete; M5 first game (*Guacamelee!*, D3D9/wined3d) playable via Steam; M5 guide (`docs/TESTING-STEAM.md` + `scripts/install-steam.sh`) ready for user validation. `./scripts/build.sh` exits 0 and `./scripts/smoke.sh` exits 0 (`wine cmd /c ver` = PASS, `D3D11 via DXMT` = PASS; DXVK+KosmicKrisp, vkd3d-proton, D3DMetal = SKIP with diagnoses in `docs/STATUS.md`).

## Next step
User validation of a DirectX 11 game in Steam (`./scripts/install-steam.sh` + `docs/TESTING-STEAM.md`), optional GPTK import for DirectX 12 (`./scripts/import-gptk.sh --open`), then begin M7 (Native ARM64 Wine `arm64ec` + FEX-Emu + native KosmicKrisp) and M6 (Guided Setup Wizard).

## Open decisions / blockers
- User manual Steam test (M5) and optional Apple ID GPTK download for D3D12.
- `steam-shim` (`steam.exe`) skipped under mingw-w64 GCC 16 `<cwchar>` vs Wine `include/msvcrt`.
- KosmicKrisp + `Vulkan-Loader` build deferred to M7 (`arm64` native stack).

## Log
- 2026-11-29 — Claude — M5 first playable game: *Guacamelee! STCE* (275390, 32-bit D3D9 via wined3d) launched from Steam with Gluon and was played by the user. Fixed `lsteamclient.so` failing to dlopen (`lstrlenW`/`lstrcpynA` undefined under `-DWINE_NO_INLINE_STRING`, which made the first unix call fault as "Access violation in steamclient_init") via `components/lsteamclient-compat/compat.c`; added `gluon_bridge.exe` (live `ActiveProcess` pid), lsteamclient registry/path wiring in `launcher/gluon`. *Captain Spirit* (845070, UE4 DX11) now passes Steam init but hangs at 0% CPU without a window (under investigation).
- 2026-11-29 — Antigravity — M5 live enabler check: moved `Info.plist.before-gluon` backup outside `Steam.app` (`~/Library/Application Support/gluon/`), deployed enabler into `/Applications/Steam.app`, relaunched Steam, and verified in `notproton.log` that `CCompatManager` force-enabled Steam Play and mapped app `292030` (*The Witcher 3*) to `gluon`.
- 2026-11-29 — Antigravity — M3/M6 enabler: built full Dobby-based universal `libgluon_enabler.dylib` (`NotProton/dylib` + Dobby `5dfc854`), added `./gluon-cli launch-steam`, and added reversible `Steam.app` enabler install + `--uninstall-enabler` to `scripts/install-steam.sh`. Commit: `a18de87`.
- 2026-11-29 — Antigravity — M2/M6 fix: updated `scripts/import-gptk.sh` to support nested `.dmg` layouts in both GPTK 3.0 and GPTK 4.0 beta 3; wired `d3d12core` & `external/` in `launcher/gluon`; added `--skip-gptk` to `scripts/install-steam.sh`; documented GPTK 3.0 (`__wine_unix_call`) vs GPTK 4.0 beta 3 (`winemac.drv` Metal hook null-deref) diagnoses in `docs/STATUS.md`. Commit: `6009e03`.
- 2026-11-29 — Antigravity — M6 (CLI): added interactive `./gluon-cli` (`setup`, `status`, `build`, `smoke`, `import-gptk`, `install-steam`) and updated `README.md`, `docs/TESTING-STEAM.md`, `docs/STATUS.md`. Commit: `d4ae94c` (`16f6905`, `5c3ce41`).
- 2026-11-29 — Antigravity — M4/M5: verified `./scripts/smoke.sh` (`wine cmd /c ver` PASS, `D3D11 via DXMT` PASS, 4 SKIPs with diagnoses); finalized `README.md`, `docs/STATUS.md`, `docs/TESTING-STEAM.md`, and recorded M6/M7 in `BRIEF.md`. Commit: `883db12` (PROGRESS hash recorded in `06ac2a3`).
- 2026-11-29 — Antigravity — M3: built universal `libgluon_enabler.dylib`, `lsteamclient` (i386/x86_64 PE + x86_64 Unix), `gluon` launcher, `compatibilitytool.vdf`/`toolmanifest.vdf` ("Gluon"), and consent-gated `scripts/install-steam.sh`. `./scripts/build.sh` exits 0. Commit: `a8d87f2`.
- 2026-11-29 — Antigravity — M2: staged DXMT v0.80, DXVK v3.2, vkd3d-proton v3.1; added `scripts/import-gptk.sh` (`--open` support) and mingw-w64 offscreen samples (`d3d9`, `d3d11`, `d3d12`). Verified `D3D11 via DXMT` passes on `Apple M5 (vendor 0x106b)`. Commit: `75141da`.
- 2026-11-29 — Antigravity — M1: Wine 11.0 built for `x86_64-apple-darwin` (`--enable-archs=i386,x86_64`) into `dist/gluon/`; `wine cmd /c ver` passed (`Microsoft Windows 10.0.19045`). Commit: `066e559`.
- 2026-11-29 — Antigravity — M0: architecture, licenses, agent files, `deps.lock`, `.gitignore`, GPL-3.0-or-later license. Commit: `8d56ddc`.
