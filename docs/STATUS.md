# Status

| Milestone | State | Notes |
|---|---|---|
| M0 Research & architecture | Done (`8d56ddc`) | `docs/ARCHITECTURE.md`, `docs/LICENSES.md`, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `deps.lock` |
| M1 Wine build | Done (`066e559`), base switched to CodeWeavers LGPL Wine 26.3.0 (2026-11-29) | `x86_64` under Rosetta 2, WoW64 `i386,x86_64`; `wine cmd /c ver` passes. Upstream Wine 11 remains available as the optional `--wine=upstream` variant (`dist/gluon-wine11`, not tracked) |
| M2 Graphics | Done (`75141da`) | DXMT v0.80 (`D3D11 via DXMT` passes on Apple M5), DXVK v3.2, vkd3d-proton v3.1, `import-gptk.sh`, D3D samples |
| M3 Steam integration | Done (`a8d87f2`) | `libgluon_enabler.dylib`, `lsteamclient` (i386/x86_64 PE + x86_64 Unix), `gluon` launcher, `Gluon` VDF manifests, `install-steam.sh` |
| M4 Smoke & docs | Done (`883db12`) | `./scripts/smoke.sh` exits 0; `README.md`, `docs/STATUS.md` up to date |
| M5 Steam testing doc | Verified in Steam | `docs/TESTING-STEAM.md` + `scripts/install-steam.sh`; enabler loaded in `Steam.app` and mapped *The Witcher 3* (`292030`) to **Gluon** |
| M6 Guided Setup Wizard | CLI ready (`./gluon-cli`) | Interactive CLI (`setup`, `status`, `build`, `smoke`, `import-gptk`, `install-steam`) |
| M7 Native ARM64 + FEX-Emu | Planned | Rosetta-free `arm64ec` Wine + FEX + native `arm64` DXMT/KosmicKrisp for peak Apple Silicon performance |

## Wine base switch (2026-11-29)
Wine base is now CodeWeavers' LGPL Wine source 26.3.0 (build: `scripts/build.sh`, ~11 min from scratch on this machine). Verified on the new `dist/gluon`: smoke PASS (ver, D3D11/DXMT, D3D12/D3DMetal); Captain Spirit via `steam://run` (1470x956 window, ~270% CPU); Guacamelee! (32-bit D3D9) 120 fps and Little Nightmares ~103 fps via the same `gluon waitforexitandrun` path (`scripts/bench.sh`). Launcher defaults added: `WINEMSYNC=1`, `winedbg.exe=d`, `mscoree,mshtml=` (a prefix created by another Wine build hangs forever in `wine.inf` at the Mono/Gecko prompt otherwise). Old upstream-Wine-11 dist kept at `dist/gluon-wine11` (untracked backup, safe to delete).

## Optional Wine 11 variant (2026-11-29)
`./scripts/build.sh --wine=upstream` rebuilds upstream WineHQ `wine-11.0` (pinned in `deps.lock` as `wine-upstream`, patches in `patches/wine-upstream/`) into `dist/gluon-wine11`, registered in Steam as **Gluon (Wine 11)** via `./scripts/install-steam.sh --with-wine11`. Known limits: no msync, no D3DMetal (see the `%gs` diagnosis below). The launcher reads `share/gluon/variant` and falls back automatically. Smoke on this variant: see `docs/PROGRESS.md`.

## Game compatibility (Steam path, 2026-11-29)
D3D11 via DXMT now works for windowed games. Root causes fixed (`da0d86f`, `f4803a3`):
- `lsteamclient.so` unresolved symbols (`lstrlenW`/`lstrcpynA`) -> string helpers in `components/lsteamclient-compat`.
- Missing `steamclient64.dll` dialog -> lsteamclient installed as builtin `steamclient64`/`steamclient`.
- No schannel TLS -> x86_64 GnuTLS + nettle built by `scripts/build-gnutls.sh`, shipped in `dist/gluon/lib`.
- DXMT "Failed to create metal view" -> fixed on upstream Wine 11 by a winemac patch; the CodeWeavers base exports `macdrv_functions` natively, so the patch was dropped.
- `DYLD_*` stripped by SIP-protected `/usr/bin/arch` -> launcher re-applies them after `arch`.

| Game | Backend | Result |
|---|---|---|
| Guacamelee! STCE (275390) | D3D9 / wined3d | Played by the user via Steam |
| Captain Spirit (845070) | D3D11 / DXMT | Via `steam://run`: ran ~90 s at ~280% CPU with a 1470x956 onscreen window, no `Unhandled`/MessageBox/metal-view errors; main menu confirmed visually in an earlier manual run |
| Little Nightmares (424840) | D3D11 / DXMT | Opened via `steam://run` (confirmed visually by the user) |
| The Witcher 3 next-gen (292030, `bin/x64_dx12`) | D3D12 / D3DMetal | Runs through `gluon waitforexitandrun` with the default NVIDIA Streamline `sl.*.dll` and builtin `nvapi64` loaded: 1470x956 onscreen window, ~190-250% CPU, no `Unhandled`. First `scripts/bench.sh witcher3` sample (startup/menu scene, not gameplay): 14.4 fps avg, ~2.4 GB RSS. Needs the per-app quirk below |

### The Witcher 3 (D3D12) root cause (2026-11-29)
The `Unhandled page fault on execute access to 0020019008070C10` was **not** NVIDIA Streamline or nvapi (disabling `nvapi64`, then `sl.*` plugins via `WINEDLLOVERRIDES`, crashed identically; Streamline just fails its GPU check, unloads its plugins and the game goes on to `D3D12CreateDevice`). It is a DLL mix: with the default `GLUON_D3D11=dxmt` the prefix gets DXMT's `dxgi.dll`, while GPTK's `d3d12.dll` calls `CreateDXGIFactory2` expecting D3DMetal's own `dxgi.dll`, so a unix dispatch pointer is NULL (the `0020019008070C10` value is the garbage SEH handler read while unwinding the `rip=0` call). A 10-line DXGI+`D3D12CreateDevice` test crashes the same way unless `GLUON_D3D11=d3dmetal` (what `smoke.sh` uses). Fix: `launcher/gluon` `APP_QUIRKS` (`292030` -> `GLUON_D3D11=d3dmetal`) plus a generic rule (exe in a `*dx12*` directory -> D3DMetal dxgi/d3d11); an exported `GLUON_D3D11` always wins, and without GPTK it falls back to DXMT. Limitation: a title that uses both D3D11 and D3D12 cannot get DXMT and D3DMetal's dxgi at the same time.

### Steam Cloud "Out of Sync" (2026-11-29)
Root cause: Steam resolves Windows cloud roots (`WinMyDocuments`, `WinAppDataLocal`, `WinSavedGames`, ...) inside `<compatdata>/<appid>/pfx/drive_c/users/steamuser` (Proton convention; NotProton's `PrefixRebuild.swift` makes `steamuser` the real profile and `crossover` a symlink to it). Wine names the profile itself: the CodeWeavers base always uses `crossover` (it ignores `USER` and `WINEUSERNAME`), upstream Wine 11 uses `$USER` (`USER=steamuser` works there, not on CX). Our prefixes only had `crossover`/`douglas`, so `cloud_log.txt` showed `Unable to resolve path with root WinMyDocuments (2)`. Fix: `ensure_steamuser()` in `launcher/gluon` runs before every launch: the profile Wine really uses is renamed to `steamuser` (or merged into an existing real `steamuser`: only missing files move, conflicts go to `<pfx>/gluon-profile-backup/<timestamp>/<name>/`, nothing is deleted) and every Wine profile name becomes a relative symlink `-> steamuser`. Wine keeps working unchanged (`%USERPROFILE%` is still `C:\users\crossover` / `C:\users\<user>`). A symlink was chosen over forcing the user name because the CX base cannot be renamed and registry/ProfileList edits are more invasive. Note: the profile's `Documents` is a Wine shell-folder link to the real `~/Documents`, so The Witcher 3 saves/settings live in `~/Documents/The Witcher 3` and Steam reaches them through `steamuser/Documents`; macOS may prompt for Documents access for Steam. Existing prefixes 292030, 845070, 424840, 275390 were migrated on 2026-11-29 (backup of `drive_c/users` taken first).

## Performance (2026-11-29)
`WINEDEBUG=-all` default in the launcher (+15-30% FPS on Captain Spirit / Guacamelee A/B), persistent per-app DXMT shader cache, `scripts/bench.sh` harness (Metal HUD log based). Details, rejected items (msync does not apply to Wine 11) and caveats (display must be awake for HUD FPS) in `docs/PERFORMANCE.md`. The Witcher 3 (DX12, D3DMetal) benchmark target now falls back to `bin/x64_dx12`.

## Smoke test results (`./scripts/smoke.sh`)
- `PASS wine cmd /c ver` — CodeWeavers Wine 26.3.0 (Wine 11.0-based) boots and prints `Microsoft Windows 10.0.19045`. (Outside strict macOS sandboxes where `wineserver` Mach port registration is allowed.)
- `PASS D3D11 via DXMT` — Verified on `Apple M5 (vendor 0x106b)` at `D3D_FEATURE_LEVEL_11_0` (max `11_1`), reading back `51 153 204 255`.
- `SKIP D3D9 via DXVK+KosmicKrisp` — KosmicKrisp not staged.
- `SKIP D3D11 via DXVK+KosmicKrisp` — KosmicKrisp not staged.
- `SKIP D3D12 via vkd3d-proton` — KosmicKrisp not staged.
- `PASS D3D12 via D3DMetal` (when GPTK is imported; `SKIP` otherwise) — works on the CodeWeavers Wine base (macOS `%gs` model, native `macdrv_functions`). It failed on upstream Wine 11 (see diagnosis below, kept as rationale for the base switch).

## Technical diagnoses
- **`D3D12 via D3DMetal` on upstream Wine 11 (historical, resolved by the CodeWeavers base) — root cause (2026-11-29):**
  - D3DMetal's unix side (`libd3dshared.dylib`) does `dlsym(RTLD_DEFAULT, "macdrv_functions")` and uses the same table layout DXMT uses (slot 0 `macdrv_init_display_devices(BOOL)` is called unconditionally, 1/2 `get_win_data`/`release_win_data`, 4 `create_metal_device`, 6/7 `view_create_metal_view`/`get_metal_layer`). Our `winemac-dxmt-metal-view.patch` now also fills slot 0 with a no-op, so the old `NULL` call is fixed (GPTK 4.0 beta 3 now gets through `DllMain`, `EnumDisplayMonitors` and `D3D12CreateDevice`'s DXGI factory step).
  - It then still faults (`Unhandled page fault ... 00007FF807CAB1E3` = `libsystem_pthread!pthread_setname_np+51`, `%gs:0` read as 0, in thread `D3DMetalWineThread`; sometimes an illegal instruction in another thread, a race). Cause: GPTK's PE DLLs (`d3d12.dll`, `dxgi.dll`) fill `gGFXTDispatch` through unix call 0 and then jump/call **directly into unix function pointers from PE code** (`D3D12CreateDevice` = `jmp [gGFXTDispatch+0x10]`, `Thunk_Thread` = `call [gGFXTDispatch+0x158]`), with no `__wine_unix_call_dispatcher` transition. That only works in CodeWeavers' Wine, where on macOS `%gs` is *never swapped*: `init_syscall_frame` pokes `Tib.Self`/`ThreadLocalStoragePointer`/`Peb` into the pthread TSD (`movq %0,%gs:0x30/0x58/0x60`) and `alloc_tls_slot` uses `TEB->Instrumentation[0]`. Upstream Wine 11 swaps `%gs` between the TEB (PE code) and the pthread TSD (unix code) on every syscall/unix call, so any pthread/libc call made directly from PE context sees `%gs:0 == TEB->Tib.ExceptionList == 0` and crashes. This cannot be fixed by exporting more `winemac.drv` symbols; it needs the CodeWeavers `%gs` model (see `third_party/wine-cx/dlls/ntdll/unix/signal_x86_64.c` ~L3070) or a wrapper layer, i.e. it is a property of the Wine base, not of winemac. Decision input for the CX Wine spike.
  - **GPTK 3.0:** fails with `unimplemented function ntdll.dll.__wine_unix_call` (removed in upstream Wine 10/11); same `%gs` constraint applies.
  - The Witcher 3 (`292030`, only `bin/x64_dx12` installed) was not usable as a D3D12 proof: any DX12 title calls `D3D12CreateDevice` and hits the same path (headless run exited silently within 75 s).
- **KosmicKrisp / DXVK / vkd3d-proton (`SKIP`):** `procrastinine/maclauncher-kosmickrisp` (`01afe442d9186433a7a60d0527ad0ae8209f58eb`) has no prebuilt GitHub release tarball. `llvm`, `libclc`, and `spirv-tools` are now installed on the host, and Metal Toolchain (`xcrun -f metal`) is available; however, Wine 11.0 in M1 was configured without `Vulkan-Loader` (`Wine was built without Vulkan support`), and building KosmicKrisp + `Vulkan-Loader` natively in `arm64` aligns directly with M7 (native ARM64 + FEX-Emu).
- **`steam.exe` (steam-shim):** not built and no longer needed; `gluon_bridge.exe` provides the live `ActiveProcess` pid.
- **FOSS D3D12 path (vkd3d-proton + KosmicKrisp), assessment only, nothing built:**
  - Driver: `third_party/kosmickrisp` = `procrastinine/maclauncher-kosmickrisp` `01afe442`, a Mesa tree (Vulkan driver `kosmickrisp`, `libvulkan_kosmickrisp.dylib`, `minimumMacOS` 26.0, host is 27.2), build driver `kosmickrisp-build.mjs` runs `meson setup -Dvulkan-drivers=kosmickrisp -Dllvm=enabled -Dshared-llvm=enabled -Dmesa-clc=enabled -Dprecomp-compiler=enabled -Dspirv-tools=enabled -Dzstd=enabled`; `kosmickrisp-targets.json` lists both `arm64` and `x86_64` targets (native `mesa_clc`/`vtn_bindgen2`/`kk_clc` run on the arm64 host), so an x86_64 driver for Rosetta-run Wine is supported by the recipe.
  - Present on host: meson, ninja, cmake, pkg-config, python3, bison/flex, spirv-as, Homebrew `llvm`/`llvm@23` (arm64 only), `libclc`, `spirv-tools`, `zstd`, Metal toolchain.
  - Missing: `node` (the recipe is `.mjs`), Python modules `mako` and `pyyaml`, `glslangValidator`, an **x86_64** `libLLVM` (Homebrew LLVM is arm64; no `/usr/local` Homebrew) if the x86_64 driver links LLVM, and the Vulkan loader + headers (`/opt/homebrew/include/vulkan` absent).
  - Wine 11 `winevulkan`: not enabled at configure time because `configure` found neither an x86_64 `libvulkan` nor `libMoltenVK` ("libvulkan and libMoltenVK 64-bit development files not found, Vulkan won't be supported", `build/wine/config.log`). Fix: build x86_64 `Vulkan-Loader` (+ Vulkan-Headers) into `build/deps-x86_64`, re-run `configure` with it on the include/library path (`--with-vulkan` is auto), rebuild `winevulkan`/`winemac.drv` vulkan bits, and point the loader to the KosmicKrisp ICD via `VK_DRIVER_FILES`. vkd3d-proton v3.1 (already staged) then needs Vulkan 1.3 features that KosmicKrisp must expose; DXVK/vkd3d runtime correctness on KosmicKrisp is untested.
  - Installing the missing tools needs your approval (Homebrew `node`, `pip install mako pyyaml`, `glslang`) and is not done.
- **D3D12 priority:** Most modern games require **DirectX 12**. Supporting D3D12 via D3DMetal (patching `winemac.drv` for GPTK 4.0) or via vkd3d-proton + KosmicKrisp (M7) is the next top priority.

## User actions
- **Enable the Steam Play Compatibility tab in `Steam.app` (M5):**
  1. Quit Steam completely (`Cmd+Q`).
  2. Run `./scripts/install-steam.sh` (or `./gluon-cli install-steam`) in your **own macOS Terminal** (macOS App Management TCC blocks background agents from modifying `/Applications/Steam.app/Contents/Info.plist` with `Operation not permitted`).
  3. Reopen Steam, right-click a Windows game (e.g., *The Witcher 3: Wild Hunt — Remastered* for DirectX 11 via DXMT) → **Properties → Compatibility** → **Force the use of a specific Steam Play compatibility tool** → **Gluon** → **Play**.
  *(Undo anytime with `./scripts/install-steam.sh --uninstall-enabler`, or test without modifying `Steam.app` via `./gluon-cli launch-steam`.)*
- **Optional: add "Gluon (Wine 11)" to the Steam picker:** after `./scripts/build.sh --wine=upstream`, run `./scripts/install-steam.sh --with-wine11 --skip-gptk` in your own Terminal (symlinks `dist/gluon-wine11` into `compatibilitytools.d/gluon-wine11`; undo with `--uninstall-wine11`), then restart Steam.
- **Enable DirectX 12 games via D3DMetal** (strongly recommended):**
  1. Run `./scripts/import-gptk.sh --open` (opens `https://developer.apple.com/download/all/?q=game`) and download the GPTK `.dmg` with your Apple ID.
  2. Run `./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg`.
