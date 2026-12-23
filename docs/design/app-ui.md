# Gluon.app UI design: setup and Home

Design reference for the setup app (`components/app`). The decision to ship a SwiftUI app in a DMG is recorded in
[ADR 0017](../adr/0017-swiftui-setup-app-distributed-as-dmg.md). The ASCII wireframes show layout, not exact copy; the
copy in the bullets is what the app shows.

## 0. Scope and basis

- Gluon.app uses the **interaction and visual patterns** common to dark, custom-chrome game launchers: a centred hero on
  first run, a stepper for multi-step setup, progress screens with a task card, a dimmed choice dialog, a FROM → TO
  change preview, and a two-column home screen. No names, icons, artwork or text are copied from any other launcher;
  copy below is Gluon's own.
- The app is written for people who are not technical. Primary text has no jargon (enabler, ad hoc, config.vdf, DXMT,
  compatdata, prefix, msync, shim, GPTK); technical wording lives only under **Details** or **Show details** (§4).
- **v1 is dark only.** The app forces the dark appearance. A light theme is not designed here; the colour tokens in §1
  are the only place a future light theme would change.
- Steam, Apple and Mac appear only in running copy, never in artifact names (`Gluon.app`, `Gluon-<ver>.dmg`).

## 1. Visual language

### 1.1 Window and chrome
- **Size:** 960 × 600 pt of content (`ContentView.windowSize`, which snapshots use too) under the hidden title bar's
  strip, not resizable. Corner radius per macOS. The window moves by dragging its background.
- **No standard title bar:** transparent, hidden title bar; the traffic-light buttons are hidden. ⌘M and ⌘W still work.
- **Top bar (full width, 56 pt high):** left = app icon (28 pt, §6.1) + **Gluon** (bold 15 pt) + small version text
  (`v<version>`, secondary). Right = three round icon buttons (32 pt, surface fill): **Settings** (`gearshape`),
  **Minimize** (`minus`), **Close** (`xmark`). Each has a tooltip and an accessible label.
- **Stepper** (setup only) sits centred below the top bar, see §1.4.

### 1.2 Colour tokens (defined once, used everywhere)

| Token | Value | Use |
|---|---|---|
| `bg.window` | `#16181D` | window background |
| `bg.surface` | `#1F2128` | cards, rows, drop zone |
| `bg.raised` | `#272A33` | hover, pressed, selected-card fill |
| `border.subtle` | `#2C2F38`, 1 pt | card borders |
| `border.selected` | `#4169E1`, 2 pt | selected radio card |
| `focus` | `#7C9BFF`, 2 pt | keyboard focus ring |
| `text.primary` | `#F2F3F5` | titles, values |
| `text.secondary` | `#9AA0AE` | body, subtitles, detail text |
| `text.tertiary` | `#8A90A0` | hints, footnotes (use only on `bg.window`) |
| `accent.blue` | `#4169E1` | primary buttons (white label, 4.8:1) |
| `accent.green` | `#5BB98C` | positive primary "Open Steam" (dark label `#16181D`, 7.3:1) |
| `status.ok` | `#5BB98C` | check icon |
| `status.warn` | `#E0A526` | amber banner tint, "Modified" badge, needs-action icons (text stays primary) |
| `status.danger` | `#E5484D` | destructive buttons, errors |

Rules: status is never colour alone (icon + text). Body text ≥ 4.5:1 against its surface.

### 1.3 Type and shape
- **Font:** system sans (SF Pro). No bundled fonts. Sentence case everywhere.
- **Hero title** 32 pt bold; **screen title** 26 pt bold; **card title** 15 pt semibold; **body** 13 pt regular
  `text.secondary`; **hint / footnote** 11 pt `text.tertiary`.
- **Section label:** 11 pt semibold, UPPERCASE, tracking +0.8, `text.secondary`. Optional right-aligned text action
  ("Refresh list") on the same baseline.
- **Cards:** `bg.surface`, 1 pt `border.subtle`, 10 pt radius, 16 pt padding.
- **Badges:** 11 pt semibold, 6 pt radius, 2 pt × 8 pt padding. Neutral = `bg.raised` with an icon; "Modified" = warn
  tint; "Recommended" = blue.

### 1.4 Stepper (setup flow only)
- Pills in a row, centred: `✓ Mode › ② Your Mac › ③ DirectX 12 › ④ Steam › ⑤ Done`, one per setup screen
  (`AppModel.setupRoutes`).
- Completed: check icon + label, `status.ok`. Current: filled `accent.blue` pill with its number. Upcoming: outlined
  pill, number, `text.tertiary`. Pills are not clickable.
- Shown on How should your games run, Check your Mac, DirectX 12, and on Connect, Preview and Progress during an
  install or a try-out. Hidden on Welcome, Home, and on Preview and Progress for Restore and Uninstall.

### 1.5 Buttons and footer
- **Primary:** blue (`accent.blue`), optionally with a leading SF Symbol (e.g. `arrow.down.circle`). Positive "Open
  Steam" is green. One primary per screen.
- **Secondary:** `bg.surface` fill, `border.subtle`, `text.primary`.
- **Text action:** `text.secondary`, underline on hover. Used for "Show details", "Check again", "Do this later".
- **Details disclosure** (`DetailsBox`): a "Details" disclosure in 12 pt secondary text that holds technical wording.
- **Footer row (every screen):** left = hint or text action; right = Back (secondary) and the primary. Footer sits 24 pt
  above the window bottom.
- **Dialogs** (`Modal`, `ConfirmDialog`): background dimmed (black 55%), `bg.surface`, 14 pt radius. A destructive
  confirm button uses `status.danger`.

### 1.6 Motion and icons
- SF Symbols only. Status icons: `checkmark.circle.fill`, `circle` (empty), `exclamationmark.triangle.fill`,
  `xmark.octagon.fill`, spinner (`ProgressView`).
- Reduce Motion: no animation; a running row shows a static `ellipsis.circle` instead of the spinner and the progress
  bar does not pulse.

## 2. Navigation and routing

- Gluon.app runs from anywhere, the disk image included: setup copies the Steam tool out of the bundle and downloads
  the runtimes ([ADR 0057](../adr/0057-downloaded-runtimes-and-per-game-variant.md)), so nothing points into the app.
- **First run** (no `setup-complete` marker): Welcome → How should your games run → Check your Mac → DirectX 12 →
  Connect to Steam → What changes in Steam (only for "Install into Steam") → Install progress → Home. Both
  choices go through Install progress, which gets the chosen runtime first.
- **Later launches:** Home. Setup screens are re-entered from Home cards; Restore and Uninstall start from Settings.
  Once setup is complete, a setup screen opened from Home (the DirectX 12 card, the Steam connection card) shows no
  stepper, and its Back and Continue lead back to Home.
- Every screen re-runs its checks on entry; saved state only decides where to start, never whether a step passed. Home
  re-reads Steam's state whenever Gluon becomes the active app, and, while it is shown, whenever the launcher writes a
  game's file (a run's runtime, requirement or pending download).
- Back is always available except during a running progress screen.

## 3. Screens

### 3.1 Welcome (hero)
- **Content:** centred app icon (96 pt); title **Play your Windows games on your Mac**; subtitle "Steam games run
  through Gluon. Setup takes a couple of minutes."; one blue button **Set up** (`arrow.down.circle` icon); hint lines
  "Needs Steam, an internet connection and a few GB of free space" and "Nothing changes in Steam until you choose."
- **Primary:** Set up. No Back. No stepper. Credit footer (§3.7).

```
+--------------------------------------------------------------+
| [icon] Gluon v0.x                          [gear] [-] [x]    |
+--------------------------------------------------------------+
|                          [  app icon  ]                      |
|           Play your Windows games on your Mac                |
|     Steam games run through Gluon. Setup takes a couple      |
|                        of minutes.                           |
|                  [ ⬇ Set up ]  (blue)                        |
|   Needs Steam, an internet connection and a few GB of free   |
|                            space                             |
|        Nothing changes in Steam until you choose.            |
+--------------------------------------------------------------+
```

### 3.1a How should your games run (runtime choice)
- **Title:** How should your games run? **Subtitle:** "Pick the default. You can change it for each game later."
- **Layout:** two radio cards side by side, of the same height (selected: `border.selected`, `bg.raised`), each with
  a title, one line, three short facts and a badge when it has one:
  - **Rosetta (x86)**, no badge: "Runs games the way most Windows games expect, through Apple's Rosetta." ·
    "Works with the most games" · "DirectX 12 through Apple's toolkit" · "Needs Rosetta".
  - **ARM native (FEX)**, *Experimental*: "Runs games on the Apple chip directly, without Rosetta." · "No Rosetta
    needed" · "Needed by some DRM, such as Denuvo" · "No DirectX 12 yet".
  - The facts about Rosetta and DirectX 12 follow the runtime's properties (`needsRosetta`, `supportsD3D12`,
    `supportsD3DMetal`), so they change by themselves when a runtime does. The DRM line is a fact about some DRM:
    some need the x86 debug registers, which only ARM native gives a game, and Denuvo is an example; Gluon does not
    detect DRM.
  - A runtime this Mac cannot run shows "Needs macOS N" in place of its badge and cannot be picked.
- **No preselection on a first install:** neither card is selected until the user picks one. A saved
  `defaultVariant` that this Mac supports (re-running setup) stays preselected.
- Under the cards: "If a game has problems, try it with the other one from the Gluon window."
- **Footer:** left = "Gluon downloads it during setup (1.4 GB)." (the size from the runtime catalog; hidden when no
  runtime is chosen yet, or when the chosen one is already installed and current). When the chosen runtime cannot be
  downloaded and is not installed, the line says why instead, in amber with the warning icon (`RuntimeDownloadGate`):
  "Getting the list of runtimes…" (plain) while the catalog is being fetched; "Gluon could not fetch the list of
  runtimes. Check your internet connection and try again." with a **Try again** link when no catalog could be had;
  "A newer runtime needs the latest Gluon. Update Gluon to get it." for a runtime of a newer format; and the messages of
  a runtime too old or a development copy. Right = Back (Welcome), **Continue** (Check your Mac), disabled until a
  runtime is chosen and it is installed or can be downloaded.
- The choice becomes `defaultVariant` in `settings.json` when the install finishes.
- **Backend:** `RuntimeCatalogLoader` (the signed runtime catalog: fetched at launch, cached for offline use),
  `RuntimeDownloadGate`, `RuntimeStore` (what is installed).

### 3.2 Check your Mac (task list)
- **Title:** Check your Mac. **Subtitle:** "Gluon needs all of these to work. Continue turns on when they are ready."
- **Layout:** one task card. Each row has a status icon, the name, the detail on a second line (so long translations
  never clip), and an inline action on the right. All rows are required (Rosetta only when needed):
  1. **Apple chip**: "This Mac has an Apple chip." Intel: "This Mac has an Intel chip. Gluon only works on Macs with an
     Apple chip (M1 or newer)."
  2. **macOS version**: "macOS 15.x". It always passes: macOS does not open the app below its minimum
     (`LSMinimumSystemVersion`).
  3. **Rosetta (Apple's translator)**: "Installed." or "Not installed yet. Gluon needs it to run Windows games." Action
     **Install** opens the standard administrator prompt (`softwareupdate --install-rosetta`). A failed or cancelled
     install says "The install did not finish. Press Install again and enter your Mac password when asked." Required
     only when the chosen runtime is Rosetta (x86) or a Rosetta (x86) runtime is installed; otherwise a missing Rosetta
     reads "Not installed, and not needed: ARM native (FEX) runs without it." and does not hold Continue back.
  4. **Steam**: "Found at /Applications/Steam.app." Not found: "Steam is not installed. Download it, install it, then
     press Check again." Action **Download Steam** (opens the browser).
  5. **Free space**: "182 GB free (about 6 GB needed)." Short: "Only X GB free. Gluon needs about 6 GB. Free up some
     space, then check again." The need is four times the chosen runtime's download (archive plus unpacked runtime),
     and never less than 2 GB, which is all that is needed when that runtime is already installed.
- **States per row:** spinner "Checking…" · ✓ done · empty circle waiting · ! needs action + button · ✕ error with the
  plain reason.
- **Footer:** left = **Show details** (raw result of every check, or the log) and, while any row needs action or
  failed, **Check again**; right = Back, Continue (enabled when every row is ✓).
- **Backend:** `SystemCheck` (arch, macOS version, Rosetta, Steam path, free space).

```
+--------------------------------------------------------------+
|   (✓ Your Mac) › (2 DirectX 12) › (3 Steam) › (4 Done)       |
+--------------------------------------------------------------+
| Check your Mac                                               |
| Gluon needs all of these to work. Continue turns on when ... |
| +----------------------------------------------------------+ |
| | (✓) macOS version                                        | |
| |     macOS 15.5                                           | |
| | (!) Rosetta (Apple's translator)            [ Install ]  | |
| |     Not installed yet. Gluon needs it to run Windows ... | |
| | ... Apple chip, Steam, Free space                        | |
| +----------------------------------------------------------+ |
| Show details  Check again            [ Back ]  [ Continue ]  |
+--------------------------------------------------------------+
```

### 3.3 DirectX 12 (a regular step)
Every Mac user has an Apple ID and can download Apple's free Game Porting Toolkit, so this is a normal setup step, not
an optional extra. The screen's job is to explain clearly how to get it. The toolkit is D3DMetal, which only a runtime
with `WineVariant.supportsD3DMetal` (today Rosetta (x86)) uses. The step is there whatever runtime is chosen, because
when the runtime suggested for a game cannot run DirectX 12, a launch runs it on the first runtime that can
(`WineVariant.replacement`, today Rosetta (x86)), which uses the toolkit.
- **Title:** Add DirectX 12 support. **Subtitle:** "Many recent games use DirectX 12. Gluon runs them with Apple's free
  Game Porting Toolkit. Gluon can't include it, but getting it takes a few minutes."
- **Runtime note** (an info banner under the subtitle, only when the runtime chosen in setup, or the default outside
  setup, cannot run DirectX 12 games; it names the runtime a launch picks for them, `WineVariant.replacement`): "With
  ARM native (FEX) as the default, these games run with Rosetta (x86)."
- **Layout:** two cards side by side, each with a number badge, written as a short how-to.
  1. **Download it from Apple**: "1. Sign in with your Apple ID (the same one you use on this Mac)" · "2. Download Game
     Porting Toolkit (a .dmg file)" · "3. Come back here." Button **Open Apple's download page** (blue, `safari`).
     **Details** explains that the toolkit is Apple's translation layer for DirectX 12 and stays on this Mac only.
  2. **Add it to Gluon**: drop zone (dashed `border.subtle`, 2 pt, 100 pt high): "Drop the .dmg file here, or click to
     choose it." Accepts disk images only; click opens `NSOpenPanel`; while importing it shows "Adding the toolkit…".
     Gluon also looks in ~/Downloads and offers a found file: "Found Game_Porting_Toolkit_4.0.dmg in Downloads." with
     **Add it**; the line wraps instead of truncating.
- **Ready state** (replaces the drop zone): green check, **DirectX 12 ready**, "Game Porting Toolkit added. Source:
  <file name>." and a **Replace** text action that brings the drop zone back.
- **Errors** (red, under the drop zone): a plain reason, such as a file that is not the toolkit, not enough space, or a
  file Gluon could not open.
- **Footer:** left = **Do this later**, which asks "Do this later?" ("DirectX 12 games won't start until you add it. You
  can add it any time from the Gluon window."); right = Back, **Continue** (enabled after import).
- **Backend:** `GptkImporter` (`hdiutil attach -readonly -nobrowse`, copy, `hdiutil detach`; the same Swift code as
  `gluon-setup import-gptk`, [ADR 0022](../adr/0022-setup-steps-native-in-swift.md); destination
  `~/Library/Application Support/gluon/gptk`), `NSWorkspace.open` for Apple's page.

```
+--------------------------------------------------------------+
| Add DirectX 12 support                                       |
| Many recent games use DirectX 12. Gluon runs them with ...   |
| +-------------------------+  +-----------------------------+ |
| | (1) Download it from    |  | (2) Add it to Gluon         | |
| |     Apple               |  | ┌ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┐   | |
| | 1. Sign in ...          |  |   Drop the .dmg file here,  | |
| | 2. Download ...         |  |   or click to choose it.    | |
| | 3. Come back here.      |  | └ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┘   | |
| | [ Open Apple's page ]   |  | Found ...dmg in Downloads.  | |
| | > Details               |  |                  [ Add it ] | |
| +-------------------------+  +-----------------------------+ |
| Do this later                             [ Back ] [Continue]|
+--------------------------------------------------------------+
```

### 3.4 Connect to Steam (choice)
- **Title:** Connect to Steam. **Subtitle:** "Choose one. Both can be undone."
- **Layout:** two large radio cards, keyboard-selectable; the middle area scrolls so nothing is pushed off screen.
  - **Install into Steam**: *Recommended* badge. "Your Windows games in Steam will run with Gluon. You can undo it any
    time." Tag **Changes Steam**.
  - **Try it without changing Steam**: "Opens Steam with Gluon from here. Steam.app itself is not modified." Tag
    **Steam.app untouched**.
  - Selected card: `border.selected` 2 pt, `bg.raised` fill.
- **Try-out only when it can work** (`SteamSetup.canTryOut`): if Steam.app's main binary is signed with the Hardened
  Runtime, dyld ignores the injection, so the screen shows only the Install card, without radio or badge, and the
  subtitle "Add Gluon to Steam to play your Windows games."
- **Checkbox** **Use Gluon for all Windows games** (on by default), captions "Native Mac games stay native. You can
  still pick another tool per game." and "You can change this later on the Home screen."
- **Steam not found:** warning "Steam was not found on this Mac. Go back, install Steam, then check again." and the
  primary button stays disabled.
- **Footer:** left = hint "Steam will be closed and reopened." (Install only); right = Back, primary **Install into
  Steam** (goes to §3.5) or **Open Steam**, following the selected card.
- **Several Steam installs:** the choice dialog (§3.4a) asks which one to use first.

**3.4a Choice dialog (modal, used when several Steam installs exist)**
- Dialog style of §1.5, 520 pt wide.
- Title "Which Steam should Gluon use?" · subtitle "Gluon found more than one copy of Steam on this Mac. Pick the one
  you use."
- Radio rows: path + tag line, "Found" or "Not found on this Mac" (disabled row, `text.tertiary`). Selected row: blue
  border.
- Footer: **Cancel** (secondary), **Continue** (primary, disabled until a row is selected).

**3.4b Steam is open and App Management**
- Steam running at install → "Quit Steam now?" ("Steam is open. Gluon will close it and open it again when finished.
  Downloads in progress will pause."), **Quit Steam** / **Cancel**.
- macOS blocks the change to Steam.app → `AppManagementDialog`: "Gluon needs permission to change Steam.", "macOS asks
  you to allow this once. It only takes a moment.", then numbered steps (open Privacy & Security › App Management, turn
  on the switch next to Gluon, come back and try again). Buttons **Open System Settings** (default) and **Close**.

### 3.5 What changes in Steam (change preview)
- **Title:** What changes in Steam. **Subtitle:** "Nothing changes until you choose Install." (Restore and Uninstall:
  "Nothing changes until you choose.")
- **FROM → TO:** two cards joined by an arrow.
  - Install: **Steam today** ("Gluon: not set up", "Steam app: untouched") → **Steam with Gluon** ("Gluon: ready to
    use", "Steam app: updated" with an amber **Modified** badge).
  - Restore and Uninstall: **Steam with Gluon** ("Gluon: set up", "Steam app: updated") → **Steam as before** ("Gluon:
    removed", "Steam app: back to the original").
- **Amber banner** (`status.warn` tint, `exclamationmark.triangle.fill`) in plain words:
  - Install: "Gluon adds a small helper to Steam so Steam can use it." · "You choose Gluon for a game in its Properties,
    under Compatibility." · "Gluon is also used for every Windows-only game." (only if the checkbox is on).
  - Restore: "Steam goes back to how it was before Gluon."
  - Uninstall: "Removes Gluon's files and its Steam changes. Your games are not deleted." · "Move Gluon to the Trash to
    finish."
- **Checkbox** (install only, same as §3.4) with "You can change this later on the Home screen."
- **Backup note:** "A backup of Steam's settings is saved first."
- **Details:** the ad hoc re-signature of Steam.app, the compatibility tool registration (or their removal), and the
  backup folder `~/Library/Application Support/gluon/backups`.
- **Footer:** left = hint "Steam will be closed and reopened."; right = Back and **Install** (blue, default), or a red
  **Restore Steam** / **Uninstall Gluon** that opens a confirmation (§3.8).

### 3.6 Install progress (build-progress pattern)
- **Title:** Setting up Gluon (Restoring Steam, Removing Gluon). **Subtitle:** "You can keep using your Mac. Steam will
  reopen when done."
- **Header right:** "Step n of N". No percentage and no time estimate, because the duration is unknown.
- **Bar:** one segment per step; done segments are blue, the running one pulses (static with Reduce Motion), a failed
  one is red.
- **Task card:** one row per step. Done and waiting rows show only the title (done rows add elapsed seconds); running
  and failed rows show a detail line.
  - Install: **Get <runtime>** (e.g. "Get Rosetta (x86)"; "Downloading… 450 MB of 1.1 GB", "Checking the download…",
    "Unpacking…", "Checking the signature…", or "Already installed"; when it cannot be downloaded, the reason the
    Variant step shows) · **Quit Steam** · **Get Steam's compatibility files** · **Connect Gluon to
    Steam** · **Prepare the Steam app** ("Preparing the Steam app. This can take a minute…") · **Use Gluon for Windows
    games** (only if the checkbox is on) · **Reopen Steam**. The runtime comes first so Steam stays open during the
    download.
  - Try-out: **Get <runtime>** · **Quit Steam** · **Open Steam with Gluon** ("Opening Steam…"; when Steam cannot be
    set up or opened, the reason and "you can also go back and choose Install into Steam").
  - Restore: Quit Steam · Remove Gluon from Steam · Reopen Steam. Uninstall: Quit Steam · Remove Gluon from Steam ·
    Remove Gluon's files.
- **Footer:** left = **Show details** (last 30 log lines); right = **Cancel**, which asks "Undo the steps so far?"
  ("Gluon will stop and put back what it already changed.", **Undo and stop** / **Keep going**); during the download
  nothing in Steam has changed, so it only stops and goes back to Connect. While Steam.app is
  being prepared, or while Steam opens with Gluon, Cancel is disabled and reads "Please wait…", because neither can be
  interrupted safely.
- **Failure:** the failing row turns ✕ with a plain reason; subtitle "This did not finish. Nothing is broken: you can
  try again."; footer **Try again** (default) and, after a failed install, **Restore Steam**; after a failed
  try-out **Back** (to Connect to Steam) and after a failed removal **Back** (to Home).
- **Backend:** `SetupJobPlan` lists the steps; `SetupFlow.provideRuntime` downloads the runtime (`RuntimeInstaller`);
  `SteamControl` quits and reopens Steam; `SteamSetup` copies and registers the tool, installs the enabler and sets the
  default.

```
+--------------------------------------------------------------+
| Setting up Gluon                              Step 4 of 6    |
| You can keep using your Mac. Steam will reopen when done.    |
| [████][████][████][▒▒▒▒][    ][    ]                         |
| +----------------------------------------------------------+ |
| | (✓) Get Rosetta (x86)                            95 s    | |
| | (✓) Quit Steam                                    4 s    | |
| | (✓) Get Steam's compatibility files               2 s    | |
| | (✓) Connect Gluon to Steam                        1 s    | |
| | (◐) Prepare the Steam app                                | |
| |     Preparing the Steam app. This can take a minute…     | |
| | ( ) Reopen Steam                                         | |
| +----------------------------------------------------------+ |
| Show details                               [ Please wait… ]  |
+--------------------------------------------------------------+
```

### 3.7 Home (after setup)
Single screen for every later launch. Two columns: left 360 pt, right fills.

- **Left column**
  - Title **Gluon** (34 pt bold, no version) and a status line: "Installed in Steam", "Try-out mode", "Steam was
    updated" or "Not connected to Steam yet".
  - **Gluon was updated** card, first, when what is installed is not what the app carries
    ([ADR 0077](../adr/0077-an-update-sets-up-again.md)): "Steam still has the previous version.", "Setting up again
    resets Gluon's settings and per-game choices; your games, saves, downloaded runtimes and the Game Porting Toolkit are
    kept." and **Set up again**, which quits Steam (after asking), sets up in the current mode and reopens it. With two
    runtimes installed, or none, the runtime screen (§3.1a) asks first. The compatibility notice is hidden while the
    card shows, and in try-out mode **Open Steam** does the same as the button.
  - **DirectX 12** card: "Ready", or amber "Needs setup" / "Postponed. These games won't start yet." with an **Add**
    button. Opens §3.3.
  - **Steam connection** card: "Installed. Steam opens with Gluon every time.", "Try-out: open Steam from here.", "Not
    connected. Choose to connect.", or, when a try-out Steam.app became stock again because Steam updated itself, amber
    "Steam updated itself. Install Gluon again to keep using it." Opens §3.4.
  - **Steam compatibility** notice card, when a feature of the Steam integration failed or a game missed a Steamworks
    interface, with **Check for updates**. On a Steam build Gluon was not tested with it says Gluon needs to be updated.
  - **Use Gluon for all Windows games** (when connected): edits the global Steam Play default; hint "When on, games set
    to "Default" in their Properties → Compatibility use Gluon." The choice is saved at once, with no dialog. With Steam
    closed it is written to `config.vdf` right away. With Steam open `config.vdf` cannot be edited, so a note says
    "Takes effect the next time you open Steam from Gluon." with a **Restart Steam now** link; the note comes from
    comparing `config.vdf` with the saved choice (`SteamLibrary.globalDefaultIsGluon`) and disappears once applied.
  - Big green **Open Steam** button (full width, 52 pt high, dark label, `arrow.up.forward.app`). Every Open Steam
    applies the saved choice first, in both modes; in installed mode, with Steam open and the choice pending, it asks
    "Restart Steam to use Gluon?" (**Quit and reopen**). In try-out mode a secondary **Install into Steam** sits above
    it with "Then Steam always opens with Gluon.". When try-out Steam.app became stock again, **Install into Steam** is
    the primary instead.
  - Under the button: "Last checked <relative date>" (tertiary), hidden when never checked and in try-out mode. If
    Steam cannot be found, Open Steam is disabled and a warning says "Steam was not found on this Mac. Install Steam,
    then reopen Gluon."
- **Right column**
  - Section label **YOUR GAMES** with a **Refresh list** text action.
  - **Runtime requests** (above the games): when the launcher stopped a game because the runtime it was given is not
    installed (`pendingRuntime` with the reason `variantChosen` in the game's file), a card "<games> needs <runtime>",
    "Gluon has to download it before the game can start.", **Download** and **Not now**; a running download shows its
    progress bar instead. The request is cleared once that runtime is installed, or by Not now. A game that stopped
    because it requires what only another runtime has (DirectX 12, or D3DMetal) is a dialog, below, not a card.
  - Game cards: title; "Last played 3 days ago · 2.1 GB"; badge "Runs with Gluon" (try-out: "Runs with Gluon when
    Steam is opened from here"). Listed: installed games mapped to Gluon in `config.vdf`, and, while Gluon is the
    global default, installed games with a Wine prefix (`compatdata/<appid>/pfx`) and no other tool. An entry with an
    empty tool name is no tool of the game's own. That is the set of games Steam runs through Gluon
    ([Mac builds that cannot run](../STEAM-INTEGRATION-SPEC.md#mac-builds-that-cannot-run)). Steamworks Common
    Redistributables, which Steam installs like a game, is not listed.
  - **Runs with** on every game card: a menu with "Default: <default runtime>", "Rosetta (x86)" and "ARM native (FEX)",
    hint "If a game has problems, try the other option." For a game the launcher found to need DirectX 12, the runtime
    without it is disabled with the note after a dash in its name ("ARM native (FEX) — No DirectX 12 on ARM yet"; "No
    D3DMetal on ARM" for a game set to D3DMetal), like "Needs macOS 26" for one this Mac cannot run, and "Default:
    <runtime>" names the one the launcher uses for that game. A change of the runtime the game actually uses first asks
    "Run <game> with <runtime>?": "Each option keeps its own copy of the game's Windows files. Gluon moves your saves in
    Documents, Saved Games and AppData over to the one in use.", the warning "Progress the game keeps anywhere else can
    be lost, unless the game uses Steam Cloud.", and, when that runtime is missing, "Gluon downloads it first. The game
    can start once the download is done." (**Switch** / **Cancel**); a change that keeps the game on the runtime it uses
    is saved without asking. A runtime that is not installed is then downloaded: the card shows "Getting ready…" while
    Rosetta is checked, then a progress bar, "Downloading… 450 MB of 1.1 GB", and **Cancel** throughout. A download that
    fails says why, with **Try again**: "Not enough free space: the runtime needs about 4.4 GB and 2.1 GB is free. Free
    up some space and try again." (checked before every download), "The download did not finish. Check your internet
    connection and try again.", "The download arrived damaged, so Gluon did not install it. Try again." or "Gluon could
    not unpack the download. Try again. If it keeps happening, report a bug."
  - **Offer after a game closed early** (`pendingSuggestion` in the game's file): the launcher opens Gluon in the
    background and it comes to the front with one dialog per game, queued behind any dialog already open and shown once
    per run of the app. Title: the question, which names the game once (Steam's name, else the executable's, else "App <id>"); the
    body gives the reason. Lower DirectX: "Try <Game> with DirectX 9?", "It closed early. It also supports DirectX 9.",
    "Gluon can start this game in the lower DirectX from now on.", **Use DirectX 9**. Other runtime: "Try <Game> with
    ARM native (FEX)?", "It closed right after starting.", "Some games, such as ones whose DRM needs x86 debug
    registers, only run on ARM native." (Rosetta: "Some games run better with Rosetta."), **Use ARM native (FEX)**. Both end with where to undo it on Home (the **Use DirectX 9 for this game**
    switch, or **Runs with**) and **Not now**, which is not offered again. **Use DirectX N** sets the switch;
    **Use <runtime>** is the **Runs with** choice, with its confirmation and download.
  - **Offer for the runtime a game requires** (`pendingRuntime` with the reason `needsD3D12` or `needsD3DMetal`): the
    same dialog family and queue; a new offer for a game whose earlier one was shown is shown too. Title "<Game> uses
    DirectX 12", body "DirectX 12 only runs with Rosetta (x86) for now. Download it? (1.4 GB)"; for a game set to
    D3DMetal (its quirk, or the user), "<Game> runs with Apple's D3DMetal", "D3DMetal is only available with Rosetta
    (x86). Download it? (1.4 GB)" (the size from the catalog; without one, no size). **Not now** and **Download**.
    When the runtime cannot be downloaded by this copy of Gluon (a runtime of a newer format, for example), the
    dialog adds that message in amber ("A newer runtime needs the latest Gluon. Update Gluon to get it.") and
    **Download** is disabled.
    **Download** installs the runtime like any other download, with the progress bar on the game's card; a runtime
    that runs under Rosetta first uses setup's Rosetta check and administrator prompt, and says "Rosetta did not
    install, and this runtime needs it. Try again and enter your Mac password when asked." when it does not. **Not
    now** clears the request and nothing else, so the next start of the game asks again. After a download that fails,
    the offer comes back the next time Gluon starts.
  - Empty state: controller icon, **No games yet**, "Open Steam, pick a Windows game and press Play. It shows up here
    after it runs with Gluon."
  - Footnote: "Your games use 8.4 GB · Check for updates · Report a problem" (the size is hidden with no games; Check
    for updates fetches the runtime catalog again, so Settings shows a newer runtime, and opens the releases page,
    since app updates are manual in v1).
  - **Report a problem** (`ReportProblemDialog`, also in Settings, About): "The problem is with" picks a game, the most
    recently played one first, or "Gluon itself". Three numbered steps follow: make the problem happen again (or take
    a screenshot, for Gluon), find the log (**Show in Finder** selects `last-run.log`, or `setup.log` for Gluon; it is
    disabled, and the step says so, when there is no log) and fill in the form. **Open the form** (primary) opens the
    GitHub issue form of the app's language, filled in with the game and its runtime, the Gluon, Steam and macOS
    versions, and the Mac's model, chip and memory. Gluon sends nothing itself.
- **Credit footer (Welcome and Home only):** one centred line at the bottom of the window, 11 pt, tertiary: "Made by
  Douglas Nassif Roma Junior · ★ Star Gluon on GitHub". The second part opens https://github.com/douglasjunior/gluon;
  on hover it brightens to primary text and underlines. Never drawn over dialogs.

```
+--------------------------------------------------------------+
| [icon] Gluon v0.x                          [gear] [-] [x]    |
+--------------------------------------------------------------+
| Gluon                  | YOUR GAMES             ↻ Refresh list|
| Installed in Steam     | +----------------------------------+ |
| +--------------------+ | | Game title                       | |
| | DirectX 12         | | | Last played 3 days ago · 2.1 GB  | |
| | Ready            › | | | [✓ Runs with Gluon]              | |
| +--------------------+ | +----------------------------------+ |
| +--------------------+ |                                      |
| | Steam connection   | |                                      |
| | Installed. ...   › | |                                      |
| +--------------------+ |                                      |
| [x] Use Gluon for all  |                                      |
|     Windows games      |                                      |
| [ ▶ Open Steam ]       | Your games use 8.4 GB · Check for    |
| Last checked today     | updates                              |
|     Made by Douglas Nassif Roma Junior · ★ Star Gluon on GitHub |
+--------------------------------------------------------------+
```

### 3.8 Settings (gear)
- Opens as a dialog (§1.5) over the current screen, 880 pt wide, in two columns (In games and Help on the left; How games
  run and Remove on the right) with About across the bottom. Must fit the 960 × 600 window without scrolling.
- **In games:** toggles wired to the launcher through `settings.json` (see
  [CONFIGURATION.md](../CONFIGURATION.md)), each with a one-line explanation:
  - **Steam overlay in games**: "Shows Steam's overlay (friends, chat, screenshots) while you play."
  - **Faster multithreading (recommended)**: "Helps many games run smoother. Turn it off only if a game misbehaves."
  - **Save detailed logs for bug reports**: "Makes games a little slower. Turn it on only when asked, to help fix a
    problem."
  - "Changes apply the next time a game starts." (no Steam restart).
- **How games run:**
  - **Default for games** (segmented Rosetta (x86) / ARM native (FEX)), "Games set to Default on the Home screen use
    it.
  - One row per runtime: its name and "Installed · 4.2 GB", "Update available" (amber: the installed hash differs from
    the runtime catalog's), "Not installed" or "Development build" (linked by `gluon-setup`), with **Download**,
    **Update** and **Remove** as they apply; a development build has none. A runtime this copy of Gluon cannot download
    keeps what is installed and shows why under its row, in amber, with Download and Update disabled: "A newer runtime
    needs the latest Gluon. Update Gluon to get it.", the message of a runtime too old, or, for a runtime with
    something to download, "A development copy of Gluon installs no downloaded runtime. Link one with gluon-setup
    install." (an app signed ad hoc). When no catalog could be fetched and none is cached, one amber line under the
    rows says "Gluon could not fetch the list of runtimes. Check your internet connection and try again." with
    **Try again**. A download whose runtime is not signed by Gluon's team and notarized fails with "The download is not
    signed by Gluon's developer, so Gluon did not install it. Try again. If it keeps happening, report a bug." Remove is disabled for the default runtime ("Choose
    another default first."). A running download shows its progress bar and **Cancel**, and its failure the same
    messages as on Home. Choosing a default that is not installed downloads it and makes it the default only once it
    is installed. A runtime a game runs on is neither updated nor removed: the row says "Close the game running with
    <runtime> first."
- **Help:** **Show logs in Finder** ("Folder with the logs to attach to a bug report.") opens `~/Library/Logs/Gluon/`.
- **Remove:** red buttons that open §3.5 in removal mode:
  - **Restore Steam**: "Take Gluon out of Steam and put Steam back the way it was."
  - **Uninstall Gluon**: "Removes Gluon's files and its Steam changes. Your games are not deleted."
  - The final button asks for confirmation (`ConfirmDialog`, danger button) that states the consequences: Steam closes
    and reopens, Gluon is taken out of Steam, for Uninstall Gluon's files including the downloaded runtimes and the
    DirectX 12 toolkit are deleted, and games and saves are not deleted.
- **About** (12 pt, secondary): "Gluon v<version> · Open source, GPL-3.0-or-later" (links to LICENSE), "Made by
  Douglas Nassif Roma Junior · douglasjunior.work" (links to https://douglasjunior.work), "Source code on GitHub · ★
  Star Gluon on GitHub" (both open the repo) and "Report a problem" (opens its dialog in place of Settings). Links use `LinkText` (browser via NSWorkspace; brighten and underline on
  hover).
- **Close** (secondary) sits at the right, on the same row as the About block.

## 4. Copy and error rules

- Say what happened, then what to do, next to a button that does it: "Steam is open. Gluon will close it…". Never raw
  codes.
- No jargon in primary text. Technical words (Game Porting Toolkit internals, DXMT, enabler, `config.vdf`, ad hoc
  signing, compatibility tool registration) appear only under **Details** or **Show details**. User-facing names stay
  plain: "Rosetta (Apple's translator)", "Prepare the Steam app", "Try it without changing Steam".
- Every error offers one fix button or a clear next action; failures always offer **Try again**.
- Errors are logged to `~/Library/Logs/Gluon/setup.log`; Show details shows the last 30 lines.
- Button labels are verbs. Destructive buttons name what they undo, and **Return** never triggers them.
- Layouts must hold in longer languages such as Portuguese: text wraps instead of truncating, and long content scrolls
  or moves into a dialog rather than overflowing the window. Every setup screen's content scrolls when it is taller than
  the window (`ScreenScaffold`), with its footer pinned at the bottom, and opening "Show details" scrolls to the log;
  Home's card column and games list scroll on their own; a dialog keeps its height while it fits and scrolls inside
  otherwise (`Modal`).

## 5. Accessibility (adapted to the custom chrome)

- **Keyboard:** Return = primary action, Esc = Back or close dialog. While a dialog is open, the content behind it is
  disabled so Return and Esc never reach it. ⌘M minimize, ⌘W close, ⌘, opens Settings. Arrow keys move through choice
  cards; Space selects. Custom buttons draw a visible focus ring (`FocusRing`, `focus` token).
- **VoiceOver:** the gear, minimize and close buttons have labels and tooltips. Stepper reads "Step 2 of 4, DirectX 12,
  current". Task rows read name + status + detail. The progress bar reads "Progress, step n of N". Drop zone label:
  "Drop zone for the Game Porting Toolkit disk image. Press Choose to pick one." Hero and screen titles use the heading
  trait.
- **High contrast:** with Increase Contrast on, card borders become 2 pt `text.secondary`.
- **Reduce Motion:** see §1.6.
- **Text size:** body text never truncates; cards grow first.
- **Colour:** never the only signal; icon and text always present. Green, blue and red pass 4.5:1 with their labels.

## 6. App icon and command line

### 6.1 App icon
- Original vector mark (`AppIconView` in `AppIconView.swift`): a "G" ring, blue to green, whose open end releases a
  glowing particle (a gluon), on a navy tile. The same view is the top bar icon and the Welcome hero.
- `Gluon --icon <png>` renders it at 1024 px (80% tile with a soft shadow, Apple template proportions);
  `build-app.sh` derives every `.iconset` size (16 to 512, @1x and @2x) and runs `iconutil` to produce `AppIcon.icns`.

### 6.2 Command line
- `--help` / `-h` print usage. An unknown `--option` prints usage and exits 2 instead of opening the UI. `--dry-run`
  changes neither Steam nor any file.
- `--snapshot <dir>` (debug builds only) is fully headless (`NSApplication` policy `.prohibited`, off-screen window, no
  Dock icon, a watchdog) and always exits. It writes one PNG per screen and state: errors, needs-action rows, DirectX 12
  postponed, App Management help, Restore and Uninstall preview and confirmation, the runtime choice, a runtime
  download in progress, a runtime request, the offers for DirectX 12 and D3DMetal, the runtime switch confirmation,
  Settings with runtimes and with a runtime in use, empty "Your
  games", Steam not found, and more. Render another language with `-AppleLanguages "(pt-BR)"`; set
  `GLUON_APP_SUPPORT` and `GLUON_STEAM_SUPPORT` so nothing real is read.
