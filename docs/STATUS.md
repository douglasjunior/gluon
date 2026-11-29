# Status

| Milestone | State | Notes |
|---|---|---|
| M0 Research & architecture | Done (`8d56ddc`) | `docs/ARCHITECTURE.md`, `docs/LICENSES.md`, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `deps.lock` |
| M1 Wine build | Done (`066e559`) | Wine 11.0 (`x86_64` under Rosetta 2, WoW64 `i386,x86_64`); `wine cmd /c ver` passes |
| M2 Graphics | Done (`75141da`) | DXMT v0.80 (`D3D11 via DXMT` passes on Apple M5), DXVK v3.2, vkd3d-proton v3.1, `import-gptk.sh`, D3D samples |
| M3 Steam integration | Done (`a8d87f2`) | `libgluon_enabler.dylib`, `lsteamclient` (i386/x86_64 PE + x86_64 Unix), `gluon` launcher, `Gluon` VDF manifests, `install-steam.sh` |
| M4 Smoke & docs | Done (`883db12`) | `./scripts/smoke.sh` exits 0; `README.md`, `docs/STATUS.md` up to date |
| M5 Steam testing doc | Verified in Steam | `docs/TESTING-STEAM.md` + `scripts/install-steam.sh`; enabler loaded in `Steam.app` and mapped *The Witcher 3* (`292030`) to **Gluon** |
| M6 Guided Setup Wizard | CLI ready (`./gluon-cli`) | Interactive CLI (`setup`, `status`, `build`, `smoke`, `import-gptk`, `install-steam`) |
| M7 Native ARM64 + FEX-Emu | Planned | Rosetta-free `arm64ec` Wine + FEX + native `arm64` DXMT/KosmicKrisp for peak Apple Silicon performance |

## Game compatibility (Steam path, 2026-11-29)
D3D11 via DXMT now works for windowed games. Root causes fixed (`da0d86f`, `f4803a3`):
- `lsteamclient.so` unresolved symbols (`lstrlenW`/`lstrcpynA`) -> string helpers in `components/lsteamclient-compat`.
- Missing `steamclient64.dll` dialog -> lsteamclient installed as builtin `steamclient64`/`steamclient`.
- No schannel TLS -> x86_64 GnuTLS + nettle built by `scripts/build-gnutls.sh`, shipped in `dist/gluon/lib`.
- DXMT "Failed to create metal view" -> `winemac.drv` patch exports `macdrv_functions` on Wine 11.
- `DYLD_*` stripped by SIP-protected `/usr/bin/arch` -> launcher re-applies them after `arch`.

| Game | Backend | Result |
|---|---|---|
| Guacamelee! STCE (275390) | D3D9 / wined3d | Played by the user via Steam |
| Captain Spirit (845070) | D3D11 / DXMT | Via `steam://run`: ran ~90 s at ~280% CPU with a 1470x956 onscreen window, no `Unhandled`/MessageBox/metal-view errors; main menu confirmed visually in an earlier manual run |
| Little Nightmares (424840) | D3D11 / DXMT | Opened via `steam://run` (confirmed visually by the user) |

## Performance (2026-11-29)
`WINEDEBUG=-all` default in the launcher (+15-30% FPS on Captain Spirit / Guacamelee A/B), persistent per-app DXMT shader cache, `scripts/bench.sh` harness (Metal HUD log based). Details, rejected items (msync does not apply to Wine 11) and caveats (display must be awake for HUD FPS) in `docs/PERFORMANCE.md`. The Witcher 3 benchmark is pending its Steam download.

## Smoke test results (`./scripts/smoke.sh`)
- `PASS wine cmd /c ver` — Wine 11.0 boots and prints `Microsoft Windows 10.0.19045`. (Outside strict macOS sandboxes where `wineserver` Mach port registration is allowed.)
- `PASS D3D11 via DXMT` — Verified on `Apple M5 (vendor 0x106b)` at `D3D_FEATURE_LEVEL_11_0` (max `11_1`), reading back `51 153 204 255`.
- `SKIP D3D9 via DXVK+KosmicKrisp` — KosmicKrisp not staged.
- `SKIP D3D11 via DXVK+KosmicKrisp` — KosmicKrisp not staged.
- `SKIP D3D12 via vkd3d-proton` — KosmicKrisp not staged.
- `FAIL D3D12 via D3DMetal` (when GPTK is imported; `SKIP` otherwise) — `import-gptk.sh` imports both GPTK 3.0 and 4.0 beta 3 cleanly, but upstream Wine 11.0 lacks the GPTK `winemac.drv`/`ntdll` hooks.

## Technical diagnoses
- **`D3D12 via D3DMetal` (`FAIL` when imported):**
  - **GPTK 3.0:** fails with `unimplemented function ntdll.dll.__wine_unix_call` (removed in upstream Wine 10/11).
  - **GPTK 4.0 beta 3:** fails with `Unhandled page fault on read access to 0000000000000000 at address 00007FF807CAB1E3` because `libd3dshared.dylib` expects `winemac.drv` / `ntdll` Metal hooks from the Wine GPTK patchset not yet applied to upstream Wine 11.0.
- **KosmicKrisp / DXVK / vkd3d-proton (`SKIP`):** `procrastinine/maclauncher-kosmickrisp` (`01afe442d9186433a7a60d0527ad0ae8209f58eb`) has no prebuilt GitHub release tarball. `llvm`, `libclc`, and `spirv-tools` are now installed on the host, and Metal Toolchain (`xcrun -f metal`) is available; however, Wine 11.0 in M1 was configured without `Vulkan-Loader` (`Wine was built without Vulkan support`), and building KosmicKrisp + `Vulkan-Loader` natively in `arm64` aligns directly with M7 (native ARM64 + FEX-Emu).
- **`steam-shim` (`steam.exe`):** Skipped in `scripts/build-steam.sh` because Homebrew `mingw-w64` GCC 16.2 `<cwchar>` conflicts with Wine 11.0's `include/msvcrt` headers (`fwide`/`mbsinit`/`vfwscanf` not declared). Re-enable anytime with `GLUON_BUILD_SHIM=1`.
- **D3D12 priority:** Most modern games require **DirectX 12**. Supporting D3D12 via D3DMetal (patching `winemac.drv` for GPTK 4.0) or via vkd3d-proton + KosmicKrisp (M7) is the next top priority.

## User actions
- **Enable the Steam Play Compatibility tab in `Steam.app` (M5):**
  1. Quit Steam completely (`Cmd+Q`).
  2. Run `./scripts/install-steam.sh` (or `./gluon-cli install-steam`) in your **own macOS Terminal** (macOS App Management TCC blocks background agents from modifying `/Applications/Steam.app/Contents/Info.plist` with `Operation not permitted`).
  3. Reopen Steam, right-click a Windows game (e.g., *The Witcher 3: Wild Hunt — Remastered* for DirectX 11 via DXMT) → **Properties → Compatibility** → **Force the use of a specific Steam Play compatibility tool** → **Gluon** → **Play**.
  *(Undo anytime with `./scripts/install-steam.sh --uninstall-enabler`, or test without modifying `Steam.app` via `./gluon-cli launch-steam`.)*
- **Enable DirectX 12 games via D3DMetal (strongly recommended):**
  1. Run `./scripts/import-gptk.sh --open` (opens `https://developer.apple.com/download/all/?q=game`) and download the GPTK `.dmg` with your Apple ID.
  2. Run `./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg`.
