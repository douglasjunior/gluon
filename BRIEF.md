# Project: Gluon — Proton for macOS on Apple Silicon (single-player)

## Goal
Build Gluon, an open-source compatibility tool equivalent to Valve's Proton, that runs single-player
Windows games on macOS with Apple M-series chips. It must be selectable in the native macOS Steam.app,
the way NotProton does it, but WITHOUT depending on CrossOver.

## Identity
- Project name: Gluon (repository, binaries and directories: `gluon`).
- Name shown in Steam's compatibility tool picker: "Gluon".
- Do not use "Proton", "Steam", "Mac" or "Apple" in artifact names (third-party trademarks).

## Language
- ALL documentation must be written in English: README, BRIEF, everything under `docs/`, code comments,
  commit messages, script help/usage text and log messages.

## References (study before writing code)
- Proton: https://github.com/ValveSoftware/Proton (build system, proton script, lsteamclient, wine patches)
- NotProton: https://github.com/NotProtonNot/NotProton (dylib that enables Steam Play in macOS Steam,
  lsteamclient port, steam-shim, ntdll-patch). Base for the enabler and for lsteamclient.
- CodeWeavers' public LGPL Wine source (the Wine base, fetched at build time, pinned in `sbom.cdx.json`): https://media.codeweavers.com/pub/crossover/source/ (upstream Wine for reference: https://gitlab.winehq.org/wine/wine)
- DXMT (D3D10/11 → Metal): https://github.com/3Shain/dxmt
- DXVK: https://github.com/doitsujin/dxvk
- vkd3d-proton: https://github.com/HansKristian-Work/vkd3d-proton
- KosmicKrisp (Vulkan 1.4 on Metal 4, Mesa): official LunarG/Mesa driver
- Fork adding features DXVK/vkd3d-proton require: https://github.com/procrastinine/maclauncher-kosmickrisp
- Game Porting Toolkit / D3DMetal (Apple, free, NOT redistributable)
- Gcenx (Wine/GPTK builds for macOS): https://github.com/Gcenx

## Decisions already made (do not revisit)
1. Do not rewrite Proton from scratch. Reuse: the Wine base (CodeWeavers' LGPL Wine source 26.3.0, which
   already carries msync and the macOS `%gs` model GPTK needs; only the public LGPL *source* tarball is used,
   binaries of the CrossOver product are never used or redistributed), the `proton` launcher script (renamed
   `gluon`), lsteamclient (from NotProton) and the compatibility tool format. (Superseded the original
   "upstream Wine 11 + rebased Proton patches" plan on 2026-11-29 after a spike.)
2. Drop Steam Linux Runtime and pressure-vessel (Linux-only).
3. Replace fsync/esync (they depend on Linux futex) with a macOS equivalent (msync-style, using mach
   semaphores/ulock). Achieved by the CodeWeavers Wine base (`WINEMSYNC=1`, default in the launcher).
4. x86 translation: Rosetta 2 by default, FEX as a per-game option (full Rosetta is only guaranteed
   through macOS 27).
5. Graphics backend matrix, selectable per game via environment variables (`GLUON_` prefix) or config:
   | API      | Default                 | Alternatives                                  |
   |----------|-------------------------|-----------------------------------------------|
   | D3D9/10  | DXVK + KosmicKrisp      | wined3d                                       |
   | D3D11    | DXMT                    | D3DMetal, DXVK + KosmicKrisp                  |
   | D3D12    | D3DMetal                | vkd3d-proton + KosmicKrisp (experimental)     |
6. D3DMetal: NEVER commit it or download it from third parties. Write `scripts/import-gptk.sh`, which
   extracts D3DMetal from the GPTK the user downloaded with their own Apple ID and copies it into the runner.
7. Out of scope: anti-cheat (EAC/BattlEye/VAC) and multiplayer.
8. Everything open-source. Choose the project license in M0, compatible with Wine's LGPL and with
   DXVK/vkd3d-proton/DXMT/Mesa licenses.

## Milestones
- M0 — Research & architecture: read the Proton and NotProton source and write `docs/ARCHITECTURE.md`
  (components, what is reused vs. rewritten, flow Steam → enabler → Gluon runner → game) and
  `docs/LICENSES.md` (license of each component and what may or may not be redistributed).
- M1 — Wine: `scripts/build.sh` builds Wine (with the portable Proton patches) for macOS
  (x86_64 under Rosetta and/or arm64+FEX) and produces `dist/gluon/`. Test: `wine cmd /c ver`.
- M2 — Graphics: integrate DXMT, DXVK, vkd3d-proton and KosmicKrisp (fork if needed), plus
  `import-gptk.sh`. Create test samples in `tests/samples/` built with mingw-w64 (D3D9, D3D11, D3D12)
  that render offscreen, read the pixels back and exit 0 if the color matches. This keeps the tests
  automated, with no need to look at the screen.
- M3 — Steam integration: lsteamclient and steam-shim (from NotProton), the `gluon` launcher script
  adapted to macOS, compatibility tool manifests (`toolmanifest.vdf` / `compatibilitytool.vdf`) and the
  enabler (dylib, based on NotProton) that enables Steam Play in Steam.app. Find in NotProton's source
  where macOS Steam looks for compatibility tools.
- M4 — Smoke test & docs: `scripts/smoke.sh` runs every test and prints PASS/FAIL/SKIP per item;
  `docs/STATUS.md` holds each milestone's state, blockers and next steps; `README.md` gives an overview
  and quick start.
- M5 — Manual validation (done by the user, not by you): write `docs/TESTING-STEAM.md` with
  step-by-step instructions to install the enabler and the runner, pick "Gluon" in a free single-player
  DX11 game's Properties in Steam.app, and verify it runs.
- M6 — Guided Setup Wizard (CLI/GUI): a friendly, non-technical interactive CLI or native macOS GUI
  that guides the user step-by-step through installing and configuring Gluon (prerequisites, runner,
  enabler, Steam setup), and for GPTK/D3DMetal opens `https://developer.apple.com/download/all/?q=game`
  in the user's browser, explains what to download, and runs `scripts/import-gptk.sh` automatically.
- M7 — Native ARM64 + FEX-Emu (Rosetta-free): build Wine `arm64ec` (`aarch64-apple-darwin`) with
  FEX-Emu (`libarm64ecfex.dll`/`libwow64fex.dll`), native `arm64` DXMT (`aarch64-unix/winemetal.so`)
  and native `arm64` KosmicKrisp so the entire Unix/Metal/Vulkan stack runs natively on Apple Silicon
  with minimal emulation overhead.

## Progress tracking & agent handoff
This project may be continued by different AI agents (Claude Code, Antigravity, others). State must
live in the repository, never only in a chat session.

- `AGENTS.md` (created in M0): canonical agent instructions — project summary, link to BRIEF.md,
  build/test commands, conventions, and the rule "read docs/PROGRESS.md before doing anything".
- `CLAUDE.md`: contains only `@AGENTS.md`.
- `GEMINI.md`: contains only "Read and follow AGENTS.md."
- `docs/PROGRESS.md`: the handoff log, with this structure:
  1. **Current state** — active milestone, what works, what is broken (overwrite each update).
  2. **Next step** — the single most concrete next action, with file paths and commands (overwrite).
  3. **Open decisions / blockers** — anything undecided or waiting on the user.
  4. **Log** — append-only, newest first: date, agent/tool used, what was done, commit hash.

Rules:
- Read `docs/PROGRESS.md` at the start of every session before any other action.
- Update it after every milestone, every significant sub-task, and before stopping for any reason
  (including turn limits or errors), then commit it.
- Write it so that an agent with zero prior context can resume work from it alone.

## Working rules
- Environment: macOS on Apple Silicon. Install dependencies with Homebrew/Xcode CLT; never use sudo
  without asking.
- Long builds (wine, mesa) run in the background; track them through logs in `build/logs/`.
- Pin every dependency: git submodules (commit) and `sbom.cdx.json` (archive URL + SHA-256).
- One commit per milestone (or per significant sub-deliverable), with clear English messages.
- Never commit proprietary binaries (D3DMetal, CrossOver, Steam). Guard with `.gitignore`.
- When blocked on something only the user can do (Steam login, GPTK download, macOS security
  permission, SIP), record it in `docs/STATUS.md` under "User actions" and continue with the rest.
- If an experimental backend (vkd3d-proton, DXVK+KosmicKrisp) does not work, document the diagnosis
  (missing Vulkan feature, error log) instead of retrying indefinitely.
