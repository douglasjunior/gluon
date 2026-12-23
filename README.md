<p align="center">
  <img src="docs/assets/cover.svg" alt="Gluon: Windows games on Apple Silicon. Press Play in Steam." width="800">
</p>

<h1 align="center">Gluon</h1>

<p align="center">
  Play your Windows-only Steam games on an Apple Silicon Mac. Gluon is a free, open-source <b>compatibility tool</b> for
  the regular Mac Steam app: set it up once, press <b>Play</b> in Steam, and the game runs.
</p>

<p align="center">
  <a href="https://github.com/douglasjunior/gluon/releases/latest/download/Gluon.dmg"><img src="https://img.shields.io/badge/download-Gluon.dmg-4169E1?style=flat-square&logo=apple&logoColor=white" alt="Download Gluon.dmg"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-FF4F7B?style=flat-square" alt="GPL-3.0-or-later"></a>
  <img src="https://img.shields.io/badge/platform-Apple%20Silicon-000000?style=flat-square&logo=apple&logoColor=white" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 15 or later">
  <img src="https://img.shields.io/badge/DirectX-9%20%C2%B7%2010%20%C2%B7%2011%20%C2%B7%2012-339933?style=flat-square" alt="DirectX 9, 10, 11 and 12">
  <a href="https://github.com/douglasjunior/gluon/pulls"><img src="https://img.shields.io/badge/PRs-welcome-22C55E?style=flat-square" alt="PRs welcome"></a>
</p>

<p align="center"><b>English</b> · <a href="README.pt-BR.md">Português (Brasil)</a></p>

<p align="center">
  <a href="#-install"><b>Install</b></a> ·
  <a href="#%EF%B8%8F-play">Play</a> ·
  <a href="#-verified-games">Games</a> ·
  <a href="#-troubleshooting--faq">FAQ</a> ·
  <a href="#%EF%B8%8F-for-developers">Developers</a> ·
  <a href="#-license">License</a>
</p>

---

## 💡 What is Gluon?

Gluon lets the Mac version of Steam run games that only exist for Windows. It plays the same role for the Mac that
Valve's Proton plays on Linux: you keep using Steam as usual, and Gluon quietly runs the Windows game behind the scenes.
Gluon targets single-player games.

**What you get**

- 🎮 **Windows-only Steam games on your Mac**, started from the Steam app with the normal **Play** button.
- 🖼️ **DirectX 9, 10, 11 and 12** support. DirectX 12 games need Apple's free Game Porting Toolkit, which the setup app
  helps you add.
- ☁️ **Steam Cloud saves** and the **Steam overlay** (Shift+Tab, FPS counter) work.
- 🪄 **A one-click setup app**, in English and Portuguese (Brazil). No Terminal, Homebrew or Xcode needed.
- 🍎 **Native Mac games stay native.** If a game has a Mac version that runs on your Mac, Steam still runs that one.
- ↩️ **Everything is reversible.** One button puts Steam back the way it was.

## 🧭 Why Gluon?

- **It plays from the Mac Steam app.** Other approaches run the Windows version of Steam inside a Windows environment.
  Gluon is a compatibility tool for the regular Mac Steam app, the way Proton is on Linux: Steam keeps running natively
  and Gluon takes over only when you press Play on a Windows game. Steam features work through the Mac client: Cloud
  saves, the overlay, and Steam's own DRM steps that Steam for Linux runs for Proton games.
- **The goal is Proton's experience on the Mac.** Gluon follows Proton's design and reuses its open-source pieces wherever
  macOS allows.
- **No piracy and no DRM circumvention.** Gluon runs the games you own, through Steam, and lets Steam and each game's own
  protection do their work. It never patches or skips a protection.
- **The Steam client is not rewritten.** Steam stays unchanged on disk; Gluon injects behavior at run time to switch on
  Valve's own compatibility-tool paths, and one button takes it out again.
- **No recompilation or ports.** Gluon runs the original Windows games as they are. It does not recompile or port games,
  from PC or from consoles.

## ✅ Requirements

- A Mac with **Apple Silicon** (M1 or later).
- **macOS 15 (Sequoia) or later.**
- The [**Steam**](https://store.steampowered.com/about/) app for Mac, installed.
- Free disk space for the runtime that runs your games: Gluon downloads it during setup and checks the space first.
- For **DirectX 12 games** only: an **Apple ID**, to download Apple's free
  [Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/) (a `.dmg`). Gluon cannot include it,
  but the setup app walks you through it and adds it for you.

Rosetta 2 is also needed for the default runtime; the setup app checks for it.

## 📦 Install

**[⬇️ Download the latest Gluon.dmg](https://github.com/douglasjunior/gluon/releases/latest/download/Gluon.dmg)** (all
versions are on [GitHub Releases](https://github.com/douglasjunior/gluon/releases))

1. Open the downloaded `.dmg` and drag **Gluon** into **Applications**. Run it from Applications, not from the disk
   image.
2. **Open it for the first time.** Double-click Gluon. macOS asks you to confirm opening an app downloaded from the
   internet; click **Open**.
3. **Follow the setup.** It takes a few minutes:
   - **How should your games run?** Pick the default: **Rosetta (x86)**, recommended, or **ARM native (FEX)**,
     experimental and without DirectX 12 yet. Gluon downloads it (this needs the internet).
   - **Check your Mac:** Gluon checks the chip, macOS, Rosetta 2, Steam and free space.
   - **DirectX 12:** many recent games need it. The app explains how to download Apple's free Game Porting Toolkit (sign
     in with your Apple ID), then you drop the `.dmg` into the Gluon window. If you choose "Do this later", DirectX 12
     games won't start until you add it from the Gluon window.
   - **Connect to Steam:** click **Install into Steam**. Gluon is added to Steam so you can just press Play, and you can
     undo it any time from the Gluon window. You can also tick **Use Gluon for all Windows games**. If Gluon was
     installed into Steam before, the screen also offers **Try it without changing Steam**: Steam is left as it is and
     Gluon works whenever you open Steam from the Gluon window.
4. **Allow App Management** when macOS asks: **System Settings → Privacy & Security → App Management**, turn on the
   switch next to Gluon. This lets Gluon change `Steam.app`; the app shows these steps if it needs them.

Steam is closed and reopened during setup, so save what you are doing first.

**Updating Gluon:** replace the app in Applications and open it. When what is installed is the previous version's, the
Gluon window says so; click **Set up again**. That resets Gluon's settings and per-game choices, and keeps your games,
saves, downloaded runtimes and the Game Porting Toolkit.

<details>
<summary>Verify the download</summary>

Each release also has a `.sha256` file: `shasum -a 256 -c Gluon.dmg.sha256`.

</details>

## ▶️ Play

1. Open Steam and press **Play** on a Windows-only game. If **Use Gluon for all Windows games** is on (you can change it
   any time on the Gluon home screen), that is all: games set to **Default** in their **Properties → Compatibility** use
   Gluon.
2. To choose Gluon for one specific game: right-click it in Steam → **Properties → Compatibility** → in **Select
   compatibility tool**, pick **Gluon**.

Tips:

- Use **borderless** or **windowed** mode instead of exclusive fullscreen. Exclusive fullscreen can lose keyboard input.
- The first launch of a DirectX 12 game can sit on a black screen or "Preparing Shaders" for **a few minutes** while
  shaders are compiled. Wait for it: later launches are much faster.
- Lower the graphics preset if the game is slow; Apple Silicon performance varies a lot by title.

If a game has problems, switch it to the other runtime from its card in the Gluon window (**Runs with**). The card also
opens other programs installed with the game, such as its launcher's settings (**Other programs**), shows what only you
can do for it (**Show tips**) and starts its Windows over (**Reset**; local saves go to the Trash with it).

Advanced users can tweak behaviour with Steam launch options: see [docs/CONFIGURATION.md](docs/CONFIGURATION.md).

## 🎮 Verified Games

Guacamelee!, Captain Spirit, Little Nightmares, The Witcher 3 (next-gen) and Hogwarts Legacy have been verified so far.
See the [compatibility list](docs/GAMES.md) for details, notes and how to report a game.

## 🛟 Troubleshooting & FAQ

<details>
<summary><b>A game does not start</b></summary>

- If it uses DirectX 12, make sure the Game Porting Toolkit was added (open Gluon; the DirectX 12 step shows "DirectX 12
  ready").
- Make sure Gluon is selected for the game (see [Play](#%EF%B8%8F-play)) or set as the default.
- Look at the log: `~/Library/Application Support/gluon/last-run.log`. For more detail, set the Steam launch option
  `/usr/bin/env GLUON_LOG=1 %command%`, start the game again and read the log.
- Setup problems are logged in `~/Library/Logs/Gluon/setup.log` (Gluon → Settings → **Show logs in Finder**).
- To report it, click **Report a problem** in the Gluon window, or
  open the form on GitHub: [report a game](https://github.com/douglasjunior/gluon/issues/new?template=1-game-en.yml) or
  [a problem with Gluon](https://github.com/douglasjunior/gluon/issues/new?template=2-app-en.yml).

</details>

<details>
<summary><b>Does Steam Cloud work?</b></summary>

Yes. Saves sync through Steam Cloud like on any other platform. If a game says "Out of Sync" or "Unable to resolve
path", run the **Install into Steam** step again from Gluon and re-select Gluon for that game. macOS may ask whether
Steam can access your Documents folder; allow it.

</details>

<details>
<summary><b>How do I undo everything or uninstall?</b></summary>

Open Gluon → **Settings**. **Restore Steam** puts Steam back the way it was before Gluon (your games are not touched).
**Uninstall Gluon** also removes Gluon's files and its Steam changes; afterwards, move Gluon to the Trash.

</details>

<details>
<summary><b>Is it safe? Does it include Apple or CrossOver software?</b></summary>

Gluon is open source (GPL-3.0-or-later) and all of its code is public. It does not include any Apple or CrossOver
binaries: the DirectX 12 layer (D3DMetal) comes from Apple's Game Porting Toolkit, which you download yourself with your
Apple ID and which stays on your Mac. To work, Gluon makes a reversible change to `Steam.app` (it backs up what it
changes first) unless you use the try-out mode. Gluon is signed with a Developer ID and notarized by Apple.

</details>

<details>
<summary><b>Will it run multiplayer games with anti-cheat?</b></summary>

Gluon targets single-player games. Anti-cheat systems are not a goal.

</details>

<details>
<summary><b>Steam shows no "Gluon" entry</b></summary>

Use **Install into Steam** in the Gluon window (Steam must be closed and Gluon needs App Management permission), then
reopen Steam. In try-out mode, open Steam from the Gluon window every time. If Steam updated itself, Gluon asks you to
install it into Steam again.

</details>

## 🛠️ For developers

Build from source, run the tests and package the app: [docs/BUILDING.md](docs/BUILDING.md). Cutting a release and
signing: [docs/RELEASING.md](docs/RELEASING.md). Launch-option variables:
[docs/CONFIGURATION.md](docs/CONFIGURATION.md).

## 🧠 How it works

Gluon is built from Wine (CodeWeavers' LGPL source), Metal-based graphics layers (DXMT, D3DMetal) and Valve's Steamworks
bridge ideas. Components, the Proton comparison, graphics backends, the tool and its runtimes and design notes are in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Benchmarks are in [docs/PERFORMANCE.md](docs/PERFORMANCE.md) and the
project status and roadmap in [docs/STATUS.md](docs/STATUS.md). The reasons behind the main design choices are in the
[architecture decision records](docs/adr/README.md).

## 🤖 How Gluon is developed

Gluon's code is written by AI coding agents and reviewed by the maintainer,
[Douglas Junior](https://douglasjunior.work). The agents work through
[agent-remote-control](https://github.com/douglasjunior/agent-remote-control), the maintainer's own open-source tool,
which plans each change, writes the code and opens a pull request. Every pull request is reviewed by the maintainer
before it is merged. Architecture decisions are recorded in [docs/adr](docs/adr/README.md), and the rules the agents
follow are in [AGENTS.md](AGENTS.md).

## 🤝 Contributing

Bug reports, game compatibility reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## 🙏 Credits

Gluon stands on the shoulders of [Wine](https://www.winehq.org/) and [CodeWeavers](https://www.codeweavers.com/),
[Proton](https://github.com/ValveSoftware/Proton) by Valve, [DXMT](https://github.com/3Shain/dxmt),
[DXVK](https://github.com/doitsujin/dxvk), [vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton),
[Dobby](https://github.com/jmpews/Dobby), and Apple's Game Porting Toolkit (D3DMetal), which users import themselves and
which is never redistributed.

## 📄 License

Gluon is licensed under **GPL-3.0-or-later** (see [LICENSE](LICENSE)). Bundled components keep their own licenses: see
[docs/LICENSES.md](docs/LICENSES.md).

Gluon is an independent project. It is not affiliated with, endorsed by or sponsored by Valve, Apple, CodeWeavers or
Microsoft. Steam, Proton, macOS, Apple Silicon, Metal, CrossOver and Windows are trademarks of their respective owners.

---

## 🌐 Author & More Projects

<p align="center">
  <a href="https://douglasjunior.work">
    <img src="docs/assets/portfolio-banner.svg" alt="Discover more open source projects by Douglas Junior" width="800" />
  </a>
</p>

<p align="center">
  Discover more open-source libraries, creative animation engines, and developer tools at <a
  href="https://douglasjunior.work"><b>douglasjunior.work</b></a>.
</p>
