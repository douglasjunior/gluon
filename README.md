<h1 align="center">Gluon</h1>

<p align="center">
  Run Windows games from the native macOS Steam client on Apple Silicon. Gluon is an open-source, Proton-style <b>compatibility tool</b>: pick <b>Gluon</b> in Steam's compatibility picker, press <b>Play</b>, and the game runs through Wine and a Metal-based graphics stack.
</p>

<p align="center">
  <a href="https://github.com/douglasjunior/gluon/releases/latest"><img src="https://img.shields.io/badge/download-Gluon.dmg-4169E1?style=flat-square&logo=apple&logoColor=white" alt="Download Gluon.dmg"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-FF4F7B?style=flat-square" alt="GPL-3.0-or-later"></a>
  <img src="https://img.shields.io/badge/platform-Apple%20Silicon-000000?style=flat-square&logo=apple&logoColor=white" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Wine-26.3.0%20(CodeWeavers%20LGPL)-722F37?style=flat-square" alt="Wine 26.3.0, CodeWeavers LGPL source">
  <img src="https://img.shields.io/badge/D3D11-DXMT-FFB547?style=flat-square" alt="D3D11 via DXMT">
  <img src="https://img.shields.io/badge/D3D12-D3DMetal%20(import)-339933?style=flat-square" alt="D3D12 via D3DMetal, user-imported">
  <a href="https://github.com/douglasjunior/gluon/pulls"><img src="https://img.shields.io/badge/PRs-welcome-22C55E?style=flat-square" alt="PRs welcome"></a>
</p>

<p align="center">
  <a href="#-download--install"><b>Download & Install</b></a> ·
  <a href="#-why-gluon">Why</a> ·
  <a href="#-quick-start-from-source">Build from Source</a> ·
  <a href="#-verified-games">Games</a> ·
  <a href="#-how-it-works">How It Works</a> ·
  <a href="#-wine-variants">Variants</a> ·
  <a href="#-configuration">Configuration</a> ·
  <a href="#-performance">Performance</a> ·
  <a href="#-troubleshooting--faq">FAQ</a> ·
  <a href="#-roadmap">Roadmap</a>
</p>

---

## 📦 Download & Install

**[⬇️ Download the latest `Gluon-*.dmg` from GitHub Releases](https://github.com/douglasjunior/gluon/releases/latest)**

No Terminal, Homebrew, or Xcode needed:

1. Download `Gluon-<version>.dmg` from the [Releases page](https://github.com/douglasjunior/gluon/releases/latest).
2. Open the `.dmg` and drag **Gluon** into **Applications** (do not run it from the disk image).
3. **First launch:** because Gluon is open source and not notarized by Apple, macOS blocks it once. Right-click `Gluon.app` → **Open** → **Open**, or go to **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to Gluon (on macOS 15 and later, use **Open Anyway**).
4. Follow the guided setup wizard in Gluon (it checks your Mac, walks you through optional DirectX 12 support, and connects to Steam — allow **App Management** in System Settings when prompted). Everything is reversible from Settings → **Restore Steam**.

<details>
<summary>Want to verify the download or build the DMG from source?</summary>

- Verify checksum: `shasum -a 256 -c Gluon-<version>.dmg.sha256`
- Build the DMG yourself: `./scripts/package-app.sh --version X.Y.Z -- --swift-launcher` → `dist/Gluon-<version>.dmg` + `.sha256` (see [docs/M6-INSTALLER.md](docs/M6-INSTALLER.md)). `Gluon.app` contains the LGPL source offer (`Contents/Resources/legal/SOURCE.txt`). Apple's D3DMetal is never included.

</details>

## 💡 Why Gluon?

- 🍎 **Built for the native Steam client.** Shows up as **Gluon** (and optionally **Gluon (Wine 11)**, see [variants](#-wine-variants)) in the compatibility picker. It can also be the Steam Play default: games with a native macOS build still run natively, the rest go through Gluon.
- 🍷 **LGPL Wine, source only.** The base is CodeWeavers' public LGPL Wine 26.3.0 source, downloaded and checksum-verified at build time. No CrossOver binaries are used or shipped.
- ⚡ **msync.** Mach-semaphore synchronization from the Wine base, on by default.
- 🎮 **A graphics backend per API.** DXMT for Direct3D 10/11 (straight to Metal), D3DMetal for Direct3D 12, wined3d for Direct3D 9.
- 🍏 **DirectX 12 through Apple's D3DMetal.** Gluon integrates D3DMetal from the Game Porting Toolkit as its D3D12 backend, and verified DX12 titles like The Witcher 3 run on it. Point `scripts/import-gptk.sh` at the GPTK you download from Apple and it is wired in automatically.
- ☁️ **Steam Cloud saves.** Cloud roots resolve inside the game's prefix, so saves sync.
- 🖥️ **Steam overlay works.** Shift+Tab and the FPS counter work, including D3DMetal titles.
- 🩹 **Per-game quirks, Proton-style.** A small table of per-app fixes (environment defaults, executable replacement) keyed by Steam app id. See [Per-game quirks](#per-game-quirks).
- 🧪 **Benchmark harness.** `scripts/bench.sh` launches a game exactly like Steam does and records FPS, CPU and memory.
- 🧰 **Optional upstream Wine 11 variant** built from WineHQ's `wine-11.0` tarball, side by side with the default.
- 🔭 **Roadmap beyond Rosetta 2.** Native ARM64 Wine with FEX-Emu is planned.

## 🚀 Quick Start (from source)

```bash
./scripts/build.sh                      # Wine, DXMT, enabler, lsteamclient -> dist/gluon/
./scripts/smoke.sh                      # PASS / FAIL / SKIP per backend
./scripts/import-gptk.sh --open         # optional, for DirectX 12: opens Apple's GPTK download page
./scripts/import-gptk.sh ~/Downloads/Game_Porting_Toolkit_*.dmg
./scripts/install-steam.sh --dry-run    # preview what will change in Steam
```

Then, with Steam fully quit (`Cmd+Q`), run the installer from **your own Terminal** (macOS App Management blocks background tools from modifying `/Applications/Steam.app`):

```bash
./scripts/install-steam.sh --with-wine11 --set-default
```

Reopen Steam and press **Play** on a Windows-only game: with `--set-default`, Gluon is Steam Play's default tool (native macOS games keep running natively). To pick a tool per game instead, right-click it → **Properties → Compatibility → Force the use of a specific Steam Play compatibility tool → Gluon** (or **Gluon (Wine 11)**).

Prefer a guided flow? `./gluon-cli setup` walks through every step, and `./gluon-cli` alone opens an interactive menu.

**Requirements**

- An Apple Silicon Mac. Development and testing so far were done on macOS 27.2 (Apple M5). GPTK 4.0 is recommended on macOS 27+, GPTK 3.0 is the stable fallback.
- Xcode Command Line Tools and Rosetta 2 (Wine runs as x86_64 under Rosetta 2).
- Build tools: `mingw-w64`, `bison`, `flex`, `pkg-config`, `cmake`, `meson`, `ninja`. The build scripts never install host packages: they stop and tell you what is missing.
- The native macOS Steam client.

<details>
<summary><b>What the Steam installer changes</b></summary>

`Steam.app` ships with the macOS Hardened Runtime, so Steam Play for Windows games is not available on an unmodified bundle. `./scripts/install-steam.sh` backs up `Info.plist`, installs the enabler (`libgluon_enabler.dylib`, adapted from NotProton), ad-hoc re-signs `Steam.app` and links the tool into `~/Library/Application Support/Steam/compatibilitytools.d/`. Everything is reversible:

```bash
./scripts/install-steam.sh --uninstall-enabler   # restore Steam.app
./scripts/install-steam.sh --uninstall-wine11    # remove only the "Gluon (Wine 11)" link
```

Don't want to modify `Steam.app` at all? Try `./gluon-cli launch-steam`, which attempts non-modifying injection. Other flags: `--dry-run` (preview), `--skip-gptk`, `--yes`. Full manual steps are in [docs/TESTING-STEAM.md](docs/TESTING-STEAM.md).

</details>

## 🎮 Verified Games

Guacamelee! (D3D9), Captain Spirit and Little Nightmares (D3D11 via DXMT) and The Witcher 3 next-gen (D3D12 via D3DMetal) have been verified so far. See the [compatibility list](docs/GAMES.md) for details, notes and how to report a game.

## 🧠 How It Works

```
Steam.app ──(enabler dylib loaded)──> Steam Play enabled, "Gluon" listed
   │  compatibilitytools.d/gluon_proton/{compatibilitytool.vdf,toolmanifest.vdf}
   ▼
gluon launcher (a Python rewrite of Proton's `proton` script)
   │  creates/updates the WINEPREFIX, picks the graphics backend via GLUON_* variables
   ▼
Wine (winemac.drv, x86_64 under Rosetta 2) + lsteamclient + gluon_bridge.exe
   ▼
Graphics backend ──> Metal ──> Windows game
```

Gluon is a macOS counterpart to Valve's Proton, and it reuses the same ideas where they apply:

| Layer | Proton (Linux) | Gluon (macOS) |
|---|---|---|
| Wine | Valve's fork | CodeWeavers' LGPL Wine source (26.3.0) |
| Window/display driver | winex11 / winewayland | winemac.drv |
| D3D9 | DXVK → Vulkan | wined3d → OpenGL (DXVK + KosmicKrisp opt-in, planned default) |
| D3D10/11 | DXVK → Vulkan | DXMT → Metal |
| D3D12 | vkd3d-proton → Vulkan | D3DMetal → Metal (user-imported GPTK); vkd3d-proton + KosmicKrisp experimental |
| Fast synchronization | fsync / ntsync | msync (Mach semaphores) |
| Steam bridge | lsteamclient + steam_helper | lsteamclient (Proton code via NotProton) + `gluon_bridge.exe` |
| x86 | native | Rosetta 2 (FEX/ARM64EC planned) |
| Runtime container | Steam Linux Runtime / pressure-vessel | none |

The full component list, backend matrix and design notes are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

### Graphics backends

| API | Default | Alternatives | What you need |
|---|---|---|---|
| Direct3D 12 | D3DMetal | vkd3d-proton + KosmicKrisp (experimental) | Import Apple's GPTK (free Apple ID download) |
| Direct3D 10/11 | DXMT | D3DMetal, DXVK + KosmicKrisp | Nothing, included in the build |
| Direct3D 9 | wined3d | DXVK + KosmicKrisp (opt-in) | Nothing, included in the build |
| Vulkan | not enabled yet | KosmicKrisp | Needs Mesa KosmicKrisp and Wine built with the Vulkan loader (see [docs/STATUS.md](docs/STATUS.md)) |

### Steam overlay and Steam Cloud

Both depend on how Steam on macOS identifies compatibility tools, so the internal tool id is `gluon_proton` (and `gluon_proton_wine11`), while the names you see in Steam stay **Gluon** and **Gluon (Wine 11)**. Steam only maps Cloud roots into the prefix for tools whose id contains "proton". The launcher also keeps the prefix profile compatible with Steam's cloud roots (`steamuser` alias, legacy shell folder names), never deleting anything and keeping backups under `<prefix>/gluon-profile-backup/`.

### Per-game quirks

`APP_QUIRKS` in `launcher/gluon` holds per-app fixes keyed by `SteamAppId`: environment defaults and optional `exe_replace` (run another executable instead of a broken launcher). For example, The Witcher 3 gets `GLUON_D3D11=d3dmetal` and skips its REDlauncher, which crashes under Wine. Any executable inside a `*dx12*` directory also gets `GLUON_D3D11=d3dmetal`. Turn all of it off with the Steam launch option `GLUON_NO_QUIRKS=1 %command%`.

## 🍷 Wine Variants

Two Wine bases can be built side by side and chosen per game, which lets you compare them on the same title.

| | **Gluon** (default) | **Gluon (Wine 11)** (optional) |
|---|---|---|
| Wine base | CodeWeavers LGPL Wine 26.3.0 | Upstream WineHQ `wine-11.0` + `patches/wine-upstream/` |
| Build | `./scripts/build.sh` → `dist/gluon` | `./scripts/build.sh --wine=upstream` → `dist/gluon-wine11` |
| msync | yes | no |
| D3D11 | DXMT | DXMT |
| D3D12 via D3DMetal | yes | no (falls back to vkd3d-proton or nothing, with a message on stderr) |
| Steam registration | included | `./scripts/install-steam.sh --with-wine11` |

Test the Wine 11 variant without Steam: `GLUON_DIST=dist/gluon-wine11 ./scripts/smoke.sh`.

## ⚙️ Configuration

Set these as Steam launch options (for example `GLUON_D3D11=dxmt GLUON_LOG=1 %command%`) or in your shell when testing.

| Variable | Values | Default |
|---|---|---|
| `GLUON_D3D9` | `dxvk`, `wined3d` | `wined3d` (until KosmicKrisp ships) |
| `GLUON_D3D11` | `dxmt`, `dxvk`, `d3dmetal`, `wined3d` | `dxmt` |
| `GLUON_D3D12` | `d3dmetal`, `vkd3d` | `d3dmetal` (falls back to `vkd3d` when GPTK is not imported) |
| `GLUON_ARCH` | `rosetta`, `fex` | `rosetta` |
| `GLUON_MSYNC` | `0` disables msync | `1` (default "Gluon" variant only) |
| `GLUON_LOG` | `1` = `err+all`, `2` = `err+all,fixme+all` | Wine logging off (`WINEDEBUG=-all`) |
| `GLUON_LOG_FILE` | path | `~/Library/Application Support/gluon/last-run.log` |
| `GLUON_NO_QUIRKS` | `1` disables per-game quirks | off |
| `GLUON_NO_OVERLAY_SHIM` | `1` opts out of the overlay shim | off |

An explicit `WINEDEBUG` always wins over `GLUON_LOG`. Tip: set `MTL_HUD_ENABLED=1` to show Apple's Metal performance HUD on Metal-rendered titles (DXMT, D3DMetal).

## 📈 Performance

Logging is off by default (`WINEDEBUG=-all`), which alone gave a measurable gain on log-heavy Unreal Engine titles, and DXMT keeps a persistent per-game shader cache in `~/Library/Caches/gluon/dxmt/<appid>` (the first run compiles shaders and may stutter). msync gave about +19% FPS on Little Nightmares against upstream Wine 11 in one run, with a steadier minimum, and is within noise on the other titles tested.

Measure your own setup:

```bash
./scripts/bench.sh witcher3       # also: captain-spirit, little-nightmares, guacamelee, or <appid>:<relative/exe>
```

Results are appended to `build/bench/results.tsv`. The display must be awake while the harness samples FPS. Methodology, A/B tables and things we tried and rejected are in [docs/PERFORMANCE.md](docs/PERFORMANCE.md).

## 🛟 Troubleshooting & FAQ

<details>
<summary><b>Where are the logs?</b></summary>

Each run writes `~/Library/Application Support/gluon/last-run.log` (override with `GLUON_LOG_FILE`). Raise verbosity with `GLUON_LOG=1` or `GLUON_LOG=2`. Build logs go to `build/logs/`.

</details>

<details>
<summary><b>Steam Cloud shows "Out of Sync" or "Unable to resolve path"</b></summary>

Steam only maps Cloud roots into the prefix for tools whose internal id contains "proton". Make sure the tool is registered as `gluon_proton` by running `./scripts/install-steam.sh` again (add `--with-wine11` if you use that variant). If you installed an older version, `--set-default` renames legacy mapping ids for you (Steam must be quit). Without that, re-select Gluon per game in Properties → Compatibility. macOS may ask for access to your Documents folder for Steam, because Wine's `Documents` points at your real `~/Documents`.

</details>

<details>
<summary><b>The keyboard stops working in fullscreen</b></summary>

Exclusive fullscreen can lose keyboard focus under winemac. Use borderless or windowed mode in the game's settings (in The Witcher 3, `FullScreenMode=1` in `dx12user.settings`).

</details>

<details>
<summary><b>DirectX 12 games do not start</b></summary>

Import Apple's Game Porting Toolkit first (`./scripts/import-gptk.sh`), and use the default **Gluon** variant: **Gluon (Wine 11)** cannot run D3DMetal. `./scripts/smoke.sh` reports `PASS D3D12 via D3DMetal` when it is set up, and `SKIP` otherwise.

</details>

<details>
<summary><b>Does Gluon bundle D3DMetal or CrossOver?</b></summary>

No. D3DMetal comes from Apple's Game Porting Toolkit, which you download with your own Apple ID and import locally. CrossOver binaries are not used or shipped: only CodeWeavers' public LGPL Wine source is downloaded when you build. `git ls-files | grep -Ei 'd3dmetal|crossover'` is empty by policy.

</details>

<details>
<summary><b>Will it run multiplayer games with anti-cheat?</b></summary>

Gluon targets single-player games. Anti-cheat systems are not a goal.

</details>

## 🗺️ Roadmap

- **DXVK + KosmicKrisp** for D3D9/D3D10/D3D11 and Vulkan, which would replace OpenGL for Direct3D 9. Needs Mesa KosmicKrisp and a Wine built with the Vulkan loader.
- **vkd3d-proton as a free D3D12 path** (vkd3d-proton + KosmicKrisp), experimental today and untested for correctness.
- **M6, guided setup wizard.** The interactive `gluon-cli` is ready; a fuller wizard is the next step.
- **M7, native ARM64 + FEX-Emu.** An `arm64ec` Wine with FEX and native arm64 DXMT/KosmicKrisp to drop Rosetta 2's cost on game code (`GLUON_ARCH=fex`). Not production-ready yet.

Current milestone state lives in [docs/STATUS.md](docs/STATUS.md).

## 📚 Documentation

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): components, flow, variants, quirks
- [docs/STATUS.md](docs/STATUS.md): milestones, game compatibility, diagnoses, user actions
- [docs/PERFORMANCE.md](docs/PERFORMANCE.md): benchmark method and results
- [docs/TESTING-STEAM.md](docs/TESTING-STEAM.md): Steam setup and manual validation
- [docs/LICENSES.md](docs/LICENSES.md): component licenses and redistribution rules
- [docs/PROGRESS.md](docs/PROGRESS.md): agent handoff log

## 🤝 Contributing

Issues and pull requests are welcome, and compatibility reports for more games are especially useful. Please read [AGENTS.md](AGENTS.md) for the project conventions: everything is in English, commits follow Conventional Commits, dependencies are pinned in `deps.lock`, and proprietary binaries (D3DMetal, CrossOver, Steam) are never committed. Run `./scripts/smoke.sh` before sending a change.

## 🙏 Credits

Gluon stands on the shoulders of:

- [Wine](https://www.winehq.org/) and [CodeWeavers](https://www.codeweavers.com/), for the LGPL Wine source and the macOS driver work.
- [Proton](https://github.com/ValveSoftware/Proton) by Valve, whose launcher design and `lsteamclient` code Gluon follows.
- [NotProton](https://github.com/NotProtonNot/NotProton), whose enabler, overlay shim and Steam integration ideas Gluon adapts.
- [DXMT](https://github.com/3Shain/dxmt), D3D10/11 on Metal.
- [DXVK](https://github.com/doitsujin/dxvk) and [vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton).
- [KosmicKrisp](https://github.com/procrastinine/maclauncher-kosmickrisp), the Vulkan-on-Metal driver in Mesa.
- [Dobby](https://github.com/jmpews/Dobby), used by the enabler.
- Apple's Game Porting Toolkit (D3DMetal), imported by users and never redistributed.

## 📄 License

Gluon is licensed under **GPL-3.0-or-later** (see [LICENSE](LICENSE)). Bundled and built components keep their own licenses (Wine is LGPL, DXMT, DXVK and vkd3d-proton have their own terms, and so on): see [docs/LICENSES.md](docs/LICENSES.md). D3DMetal (Game Porting Toolkit) is never redistributed.

Gluon is an independent project. It is not affiliated with, endorsed by or sponsored by Valve, Apple, CodeWeavers or Microsoft. Steam, Proton, macOS, Apple Silicon, Metal, CrossOver and Windows are trademarks of their respective owners.
