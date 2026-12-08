# Gluon.app UI design: setup and Home

Design reference for the setup app (`components/app`). The decision to ship a SwiftUI app in a DMG is recorded in
[ADR 0017](../adr/0017-swiftui-setup-app-distributed-as-dmg.md). Sections 0 to 5 are the original screen-by-screen
design (the ASCII wireframes are kept as documentation); section 6 is the later plain-language revision and wins
where they differ.

## 0. Scope and basis

- Gluon.app uses the **interaction and visual patterns** common to dark, custom-chrome game launchers: a centred
  hero on first run, a stepper for multi-step setup, progress screens with a task card, a dimmed choice dialog, a
  FROM → TO change preview, and a two-column home screen. No names, icons, artwork or text are copied from any
  other launcher; copy below is Gluon's own.
- **v1 is dark only.** The app forces the dark appearance. A light theme is not required for v1 and is
  not designed here; the colour tokens in §1 are the only place a future light theme would change.
- Steam, Apple and Mac appear only in running copy, never in artifact names (`Gluon.app`,
  `Gluon-<ver>.dmg`).

## 1. Visual language

### 1.1 Window and chrome
- **Size:** 960 × 600 pt, fixed in v1 (minimum 900 × 560 if the user resizes). Corner radius per macOS.
- **No standard title bar:** `.windowStyle(.hiddenTitleBar)`; the traffic-light buttons are hidden
  (`standardWindowButton(...).isHidden = true`). Keyboard shortcuts ⌘M and ⌘W still work.
- **Top bar (full width, 56 pt high):** left = app icon (28 pt) + **Gluon** (bold 15 pt) + small
  version text (`v<version>`, secondary). Right = three round icon buttons (32 pt, surface fill):
  **Settings** (`gearshape`), **Minimize** (`minus`), **Close** (`xmark`). Each has an accessible label.
- **Stepper** (setup only) sits centred in the top bar, below the chrome row, see §1.4.

### 1.2 Colour tokens (defined once, used everywhere)

| Token | Value | Use |
|---|---|---|
| `bg.window` | `#16181D` | window background |
| `bg.surface` | `#1F2128` | cards, rows, drop zone |
| `bg.raised` | `#272A33` | hover, pressed, selected-card fill |
| `border.subtle` | `#2C2F38`, 1 pt | card borders |
| `border.selected` | `#4169E1`, 2 pt | selected radio card, focused control |
| `text.primary` | `#F2F3F5` | titles, values |
| `text.secondary` | `#9AA0AE` | body, subtitles, detail text |
| `text.tertiary` | `#8A90A0` | hints, footnotes (use only on `bg.window`) |
| `accent.blue` | `#4169E1` | primary buttons (white label, 4.8:1) |
| `accent.green` | `#5BB98C` | positive primary, "Open Steam" / "Play" (dark label `#16181D`, 7.3:1) |
| `status.ok` | `#5BB98C` | check icon |
| `status.warn` | `#E0A526` | amber banner tint (text stays primary) |
| `status.danger` | `#E5484D` | "Replaced" badge, destructive buttons, errors |

Rules: status is never colour alone (icon + text). Body text ≥ 4.5:1 against its surface.

### 1.3 Type and shape
- **Font:** system sans (SF Pro). No bundled fonts.
- **Hero title** 32 pt bold; **screen title** 26 pt bold; **card title** 15 pt semibold;
  **body** 13 pt regular `text.secondary`; **hint / footnote** 11 pt `text.tertiary`.
- **Section label:** 11 pt semibold, UPPERCASE, tracking +0.8, `text.secondary`. Optional right-aligned
  link ("+ Check library") on the same baseline.
- **Cards:** `bg.surface`, 1 pt `border.subtle`, 10 pt radius, 16 pt padding.
- **Badges:** 11 pt semibold, 6 pt radius, 2 pt × 8 pt padding. Neutral = `bg.raised`; "Replaced"
  = danger; tags such as `DX11 · DXMT` = neutral with an icon.

### 1.4 Stepper (setup flow only)
- Pills in a row, centred: `✓ Check Mac › ② DirectX 12 › ③ Steam › ④ Done`.
- Completed: check icon + label, `status.ok`. Current: filled `accent.blue` pill with its number.
  Upcoming: outlined pill, number, `text.tertiary`. Pills are not clickable except completed ones.
- Hidden on Welcome and Done/Home; shown from "Check Mac" through "Install progress".

### 1.5 Buttons and footer
- **Primary:** blue (`accent.blue`) with a leading SF Symbol (e.g. `arrow.down.circle`). Positive
  "Open Steam" is green. One primary per screen.
- **Secondary:** `bg.surface` fill, `border.subtle`, `text.primary`.
- **Text action:** `text.secondary`, underline on hover. Used for "Show details", "Skip for now".
- **Footer row (every screen):** left = hint or text action; right = Back (secondary) and the primary.
  Footer sits 24 pt above the window bottom.

### 1.6 Motion and icons
- SF Symbols only. Status icons: `checkmark.circle.fill`, `circle` (empty), `exclamationmark.triangle.fill`,
  `xmark.octagon.fill`, spinner (`ProgressView`).
- Reduce Motion: no hero or stepper animation; spinner replaced by "Working…" text plus a static icon.
- Progress bar animates only when Reduce Motion is off.

## 2. Navigation and routing

- **First run** (no `setup-complete` marker): Welcome → Check Mac → DirectX 12 → Connect to Steam →
  Install progress (only if "Install into Steam" chosen) → Done/Home.
- **Later launches:** Home. Setup screens are re-entered from Home cards or Settings.
- Every screen re-runs its checks on entry; saved state only decides where to start, never whether a
  step passed.
- Back is always available except during a running progress screen.

## 3. Screens

### 3.1 Welcome (hero)
- **Content:** centred app icon (96 pt); title **Play your Windows games on your Mac**; subtitle
  "Steam games run through Gluon. Setup takes a couple of minutes."; one blue button **Set up**
  (`arrow.down.circle` icon); small metadata line "Needs Steam and about 2 GB of free space"
 ; hint line "Nothing changes in Steam
  until you choose."
- **Primary:** Set up. No Back. No stepper.
- **Backend:** `SystemCheck.quick()` in background on appear.

```
+--------------------------------------------------------------+
| [icon] Gluon v0.x                          [gear] [-] [x]    |
+--------------------------------------------------------------+
|                                                              |
|                          [  app icon  ]                      |
|                                                              |
|           Play your Windows games on your Mac                |
|     Steam games run through Gluon. Setup takes a couple      |
|                        of minutes.                           |
|                                                              |
|                  [ ⬇ Set up ]  (blue)                        |
|                                                              |
|        Needs Steam and about 2 GB of free space              |
|        Nothing changes in Steam until you choose.            |
+--------------------------------------------------------------+
```

### 3.2 Check your Mac (task list)
- **Title:** Check your Mac. **Subtitle:** "Gluon needs these. Continue unlocks when the required ones pass."
- **Layout:** one task card with rows in the progress-screen pattern (§3.6): status icon, name, detail
  text, inline action on the right. Rows:
  1. **Apple silicon** — "This Mac has an Apple chip." Required.
  2. **macOS version** — "macOS 14.5 or later." Required (13+ supported; error below 13).
  3. **Rosetta 2** — "Needed for Steam helpers." Action **Install** → standard admin prompt
     (`softwareupdate --install-rosetta --agree-to-license`). Required.
  4. **Steam** — "Found at /Applications/Steam.app." Not found: "Install Steam first." Action
     **Open Steam download page** (browser only). Required.
  5. **Free space** — "182 GB free (about 2 GB needed)." Short: "You have X GB; Gluon needs 2 GB." Required.
- **Footer:** left = text action **Show details** (raw command output per row); right = Back, Continue.
- **Continue** is enabled when all required rows are ✓. A failing optional row would show an amber note.
- **States per row:** spinner "Checking…" · ✓ "Done" · empty circle "Waiting" · ! "Needs action" + button ·
  ✕ error with the plain reason.
- **Backend:** `SystemCheck.run()` (arch, `sw_vers`, `/usr/libexec/oah`, Steam path, `statfs`).

```
+--------------------------------------------------------------+
| (✓ Check Mac) › (2 DirectX 12) › (3 Steam) › (4 Done)        |
+--------------------------------------------------------------+
| Check your Mac                                               |
| Gluon needs these. Continue unlocks when required pass.      |
|                                                    182 GB ok |
| +----------------------------------------------------------+ |
| | (✓) Apple silicon        This Mac has an Apple chip.     | |
| | (✓) macOS version        macOS 14.5                      | |
| | ( ) Rosetta 2            Needed for Steam helpers.       | |
| |                                          [ Install ]     | |
| | (✓) Steam                /Applications/Steam.app         | |
| | (✓) Free space           182 GB free (2 GB needed)       | |
| +----------------------------------------------------------+ |
| Show details                         [ Back ]  [ Continue ]  |
+--------------------------------------------------------------+
```

### 3.3 DirectX 12 (a regular step)
Every Mac user has an Apple ID and can download Apple's free Game Porting Toolkit, so this is a normal
setup step, not an optional extra. The screen's job is to explain clearly how to get it.
- **Title:** Add DirectX 12 support. **Subtitle:** "Many recent games use DirectX 12. Gluon runs them with
  Apple's free Game Porting Toolkit. Gluon can't include it, but getting it takes a few minutes."
- **Layout:** two cards side by side, each with a number badge, written as a short how-to.
  1. **Download it from Apple** — numbered mini-steps in plain words: "Sign in with your Apple ID (the
     same one you use on this Mac)" · "Download **Game Porting Toolkit** (the .dmg file)" · "Come back
     here." Button **Open Apple's download page** (blue, `safari`). A "Details" disclosure explains what
     the toolkit is and that it stays on this Mac only.
  2. **Add it to Gluon** — drop zone (dashed `border.subtle`, 2 pt, 100 pt high): "Drop the .dmg here, or
     click to choose one." Accepts `public.disk-image` only; click opens `NSOpenPanel`. Gluon also looks
     in ~/Downloads and offers a found file ("Found Game_Porting_Toolkit_4.0.dmg in Downloads — Add it").
- **Status card** (appears after import): green check, **DirectX 12 ready**, detail "Game Porting Toolkit
  added. Source: <file name>." Replaces the drop zone; a text action "Replace" re-opens it.
- **Errors (inline, under the drop zone):** wrong file → "That is not the Game Porting Toolkit. Download it from
  Apple's page." · not enough space → "Not enough space to add the toolkit." · mount failed → "Gluon could
  not open that file. Try downloading it again."
- **Footer:** left = text action "Do this later" (de-emphasised; shows a confirmation "DirectX 12 games
  won't start until you add it. You can add it any time from the Gluon window."); right = Back
  (secondary), **Continue** (primary, enabled after import).
- **Home:** if it was postponed, the DirectX 12 card shows an amber "Needs setup" state with an **Add**
  button (it is a to-do, not an extra).
- **Backend:** `GptkImporter.importDMG(url)` (`hdiutil attach -readonly -nobrowse`, copy, `hdiutil detach`; the same
  Swift code as `gluon-setup import-gptk`, [ADR 0022](../adr/0022-setup-steps-native-in-swift.md); destination
  `~/Library/Application Support/gluon/gptk`),
  `NSWorkspace.open` for Apple's page.

```
+--------------------------------------------------------------+
| (✓ Check Mac) › (2 DirectX 12) › (3 Steam) › (4 Done)        |
+--------------------------------------------------------------+
| Add DirectX 12 support                                       |
| Many games use DirectX 12: get Apple's free toolkit.         |
| +-----------------------+  +-----------------------------+  |
| | (1) Get the toolkit   |  | (2) Add it to Gluon         |  |
| | Download the .dmg.    |  | ┌ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┐    |  |
| | [ Open Apple's page ] |  |   Drop the .dmg here,       |  |
| |                       |  |   or click to choose one.   |  |
| +-----------------------+  | └ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┘    |  |
| (after import: ✓ GPTK 4.0 imported, Replace)                 |
| Do this later                             [ Back ] [Continue]|
+--------------------------------------------------------------+
```

### 3.4 Connect to Steam (choice)
- **Title:** Connect to Steam. **Subtitle:** "Choose one. Both can be undone."
- **Layout:** two large radio cards, keyboard-selectable (arrow keys move, Space selects).
  - **Install into Steam** — *Recommended* badge. "Games in Steam can run with Gluon. Permanent and
    reversible." Tag **Changes Steam**.
  - **Just open Steam in compatibility mode** — "Steam opens with Gluon for this session only." Tag **No changes**.
  - Selected card: `border.selected` 2 pt, `bg.raised` fill.
- **Under Install:** checkbox **Use Gluon for all Windows games** (off by default); caption
  "Native Mac games stay native. You can still pick another tool per game."
- **Footer:** left = hint "Steam will be closed and reopened." (only for Install); right = Back, primary
  (**Install into Steam** or **Open Steam**; label follows the selected card) → goes to §3.5 for Install.
- **Modal variant:** if more than one Steam is found, a choice dialog (§3.4a) asks which one to use first.
- **States:** App Management missing → amber banner "Gluon needs permission to change Steam." with
  **Open System Settings** and **Check again**. Steam running → confirmation sheet "Quit Steam now?"
  (**Quit Steam**, **Cancel**).

**3.4a Choice dialog (modal, used when several Steam installs exist)**
- Background dimmed (black 55%). Dialog 520 pt wide, `bg.surface`, 14 pt radius.
- Title "Which Steam should Gluon use?" · subtitle "Gluon found more than one copy."
- Radio rows: name + tag line, e.g. `/Applications/Steam.app` — "Found" / `~/Applications/Steam.app` —
  "Not found on this Mac" (disabled row, `text.tertiary`). Selected row: blue border.
- Footer: **Cancel** (secondary), **Continue** (primary, disabled until a row is selected).

### 3.5 What changes in Steam (change preview)
- **Title:** What changes in Steam. **Subtitle:** "Nothing changes until you choose Install."
- **FROM → TO:** two cards joined by an arrow. FROM **Steam today**; TO **Steam with Gluon**, whose
  Steam.app row carries a red **Replaced** badge.
- **Amber banner** (`status.warn` tint, `exclamationmark.triangle.fill`), listing:
  - Enabler added to Steam.app and re-signed (ad hoc).
  - Gluon registered as a Steam compatibility tool.
  - Optional: Gluon set as default for Windows-only games (only if the checkbox is on).
- **Checkbox** (same as §3.4), restated with its caption.
- **Backup note:** folder icon + "Backup first, to ~/Library/Application Support/gluon/backups".
- **Footer:** left = hint "Steam will be closed and reopened."; right = Back, **Install** (primary, blue).

```
+--------------------------------------------------------------+
| What changes in Steam                                        |
| Nothing changes until you choose Install.                    |
| +----------------------+   →   +------------------------+    |
| | Steam today          |       | Steam with Gluon       |    |
| | Gluon: not installed |       | Gluon: compat tool     |    |
| | Default: Steam Play  |       | Steam.app  [Replaced]  |    |
| +----------------------+       +------------------------+    |
| (!) Enabler added to Steam.app and re-signed.                |
|     Gluon registered as a compatibility tool.                |
|     Optional: Gluon default for Windows-only games.          |
| [x] Use Gluon for all Windows games            |
| [folder] Backup first, to ~/Library/Application Support/...  |
| Steam will be closed and reopened.      [ Back ] [ Install ] |
+--------------------------------------------------------------+
```

### 3.6 Install progress (build-progress pattern)
- **Title:** Setting up Gluon. **Subtitle:** "You can keep using your Mac. Steam will reopen when done."
- **Header right:** big percentage (34 pt bold) and "About N min left" (text.secondary). Segmented bar
  (12 segments, filled = completed tasks + current task fraction).
- **Task card:** one row per task, each with status icon, name, detail, and elapsed or estimated
  time at right:
  1. **Quit Steam** — "Done" / 4 s.
  2. **Register Gluon** — "Done".
  3. **Install enabler** — spinner, "Re-signing Steam.app…" / "0:38".
  4. **Set default** — "Windows-only games" (omitted if the checkbox was off).
  5. **Reopen Steam** — empty circle, "Waiting".
- **Footer:** left = text action **Show details** (step log); right = **Cancel** (secondary).
  Cancel asks "Undo the steps so far?" then rolls back. Cancel is disabled during Install enabler
  (re-signing cannot be interrupted safely; label says "Finishing…").
- **Failure:** the failing row turns ✕ with a plain reason; buttons **Try again** and **Restore Steam**.
- **Backend:** `Steam.quit()` (AppleScript), `ToolLink.create()`, `Enabler.install()`,
  `ConfigVdf.setDefault()`, `Steam.launch()`.

```
+--------------------------------------------------------------+
| Setting up Gluon                                    58%      |
| You can keep using your Mac. Steam reopens when done.        |
|                                     About 2 min left         |
| [██████████████████░░░░░░░░░░░░]                              |
| +----------------------------------------------------------+ |
| | (✓) Quit Steam            Done                    4 s    | |
| | (✓) Register Gluon        Done                    1 s    | |
| | (◐) Install enabler       Re-signing Steam.app…   0:38   | |
| | ( ) Set default           Windows-only games      est 5s | |
| | ( ) Reopen Steam          Waiting                 est 10s| |
| +----------------------------------------------------------+ |
| Show details                                  [ Cancel ]     |
+--------------------------------------------------------------+
```

### 3.7 Done and Home (after setup)
Single screen for every later launch. Two columns, 960 pt window: left 360 pt, right fills.

- **Left column**
  - Title **Gluon** (34 pt bold) + version badge (`v<version>`).
  - Status line: "Installed in Steam · Default for Windows games" (or "Installed in Steam" /
    "Compatibility mode, this session only").
  - Action card 1: icon + **DirectX 12** + subtitle "Ready" or, if postponed, an amber "Needs setup" with an Add button
    + chevron `›`.
  - Action card 2: icon + **Steam integration** + subtitle "Install into Steam" + chevron.
  - Big green **Open Steam** button (full width, 52 pt high, dark label, `arrow.up.forward.app`).
  - Line under button: "Gluon was last checked today." (tertiary).
- **Right column**
  - Section label **YOUR GAMES** with right-aligned link **+ Check Steam library** (re-scan).
  - Game cards (`bg.surface`, 10 pt radius): star icon if Gluon is the default for that game; title;
    subtitle "Last played 3 days ago · 2.1 GB"; badges: backend tag (e.g. `DX11 · DXMT`,
    `DX12 · D3DMetal`). Source: Steam config and compatibility logs.
  - Empty state: "No games have run with Gluon yet. Start one from Steam."
- **Footnote** (bottom of right column): "Game data uses 8.4 GB · Check for updates" (link opens the
  releases page; updates are manual in v1).
- **Top bar:** gear opens Settings (§3.8); the stepper is hidden.

```
+--------------------------------------------------------------+
| [icon] Gluon v0.x                          [gear] [-] [x]    |
+--------------------------------------------------------------+
| Gluon  [v0.x]          | YOUR GAMES      + Check Steam library|
| Installed in Steam ·   | +----------------------------------+ |
| Default for Windows    | | ★ Game title                     | |
|                        | | Last played 3 days ago · 2.1 GB  | |
| +--------------------+ | | [DX11 · DXMT]                    | |
| | DirectX 12         | | +----------------------------------+ |
| | GPTK imported    › | | +----------------------------------+ |
| +--------------------+ | | Game title                       | |
| +--------------------+ | | Last played 1 week ago           | |
| | Steam integration  | | | [DX12 · D3DMetal]                | |
| | Install into Steam›| | +----------------------------------+ |
| +--------------------+ |                                      |
| [ ▶ Open Steam ]       | Game data uses 8.4 GB · Check for    |
| (green)                | updates                              |
+--------------------------------------------------------------+
```

**Credit footer (Welcome and Home only).** One centered line at the bottom of the window, 11 pt, tertiary
text: "Made by Douglas Nassif Roma Junior · ★ Star Gluon on GitHub". The second part is a plain button that
opens https://github.com/douglasjunior/gluon in the browser; on hover it brightens to primary text and
underlines. It is hidden on setup, progress and Move screens and is never drawn over dialogs.

### 3.8 Settings (gear)
- Opens as a dimmed sheet over Home (same dialog style as §3.4a), 600 pt wide.
- **Logs:** row "Open log folder" → reveals `last-run.log` and the logs folder in Finder
  (`~/Library/Logs/Gluon/`).
- **Advanced:** toggles, each with a one-line hint and "Restart Steam to apply":
  - Overlay shim (on/off).
  - msync (on/off).
  - Verbose logging (on/off).
- **Steam and removal:**
  - **Restore Steam** — "Remove Gluon from Steam and put Steam back the way it was." Opens §3.5 in
    restore mode (TO shows "Steam as before"); destructive button `status.danger`; Cancel is default.
  - **Uninstall Gluon** — "Removes Gluon's files and its Steam changes. Your games are not deleted."
    Same preview pattern; final line "Move Gluon to the Trash to finish."
- **About (last section, secondary, 12 pt):** three compact lines: "Gluon v<version> · Open source,
  GPL-3.0-or-later" (links to LICENSE on GitHub), "Made by Douglas Nassif Roma Junior ·
  douglasjunior.work" (links to https://douglasjunior.work), "Source code on GitHub · ★ Star Gluon on
  GitHub" (both open the repo). Links use `LinkText` (browser via NSWorkspace; brighten and underline on
  hover, like the credit footer). Must fit the 960x600 window without scrolling.
- **Footer:** Close (secondary) sits at the right, on the same row as the About block.

## 4. Copy and error rules

- Say what happened, then what to do: "Steam is open. Quit Steam to continue." Never raw codes.
- Technical words (GPTK, DXMT, enabler, `config.vdf`, Rosetta, App Management, ad-hoc signing) appear only
  in detail text or under **Show details**.
- Every error offers one fix button or a clear next action; "Try again" is always present.
- Errors are logged to `~/Library/Logs/Gluon/setup.log`; Show details shows the last 30 lines for that step.
- Button labels are verbs. Destructive buttons name what they undo.

## 5. Accessibility (adapted to the custom chrome)

- **Keyboard:** Tab order follows reading order: top bar, stepper (completed pills only), content,
  footer. Return = primary, Escape = secondary/Cancel. ⌘M minimize, ⌘W close, ⌘, opens Settings.
  Arrow keys move through choice cards and game cards; Space selects.
- **VoiceOver:** every custom chrome button has a label ("Settings", "Minimize", "Close"). Stepper reads
  "Step 2 of 4, DirectX 12, current". Task rows read name + status + detail ("Rosetta 2, needs action,
  Needed for Steam helpers"). Progress exposes percentage and label. Drop zone label: "Drop zone for the
  Game Porting Toolkit disk image. Press Choose to pick one." Hero and screen titles use the heading trait.
- **High contrast:** when `accessibilityDisplayShouldIncreaseContrast` is on, card borders become 2 pt
  `text.secondary` and `text.tertiary` is raised to `text.secondary`.
- **Reduce Motion:** no hero or progress animation; spinner becomes static "Working…" text (see §1.6).
- **Text size:** layouts must survive ×1.3 without clipping; body text never truncates (grow the card first).
- **Colour:** never the only signal; icon and text always present. Green/blue/red pass 4.5:1 with their labels.

## 6. UX revision (non-technical users) — supersedes the sections above where they differ

Plain-language pass over every screen. Rules: no jargon in primary text (enabler, ad hoc, config.vdf, DXMT, compatdata,
prefix, msync, shim, GPTK); technical wording lives only under **Details** (`DetailsBox`); sentence case; every error
says what happened and what to do, next to a button that does it.

- **Snapshots / CLI.** `--snapshot <dir>` is fully headless (`NSApplication` policy `.prohibited`, off-screen window, no
  Dock icon, 180 s watchdog) and always exits. It writes one PNG per screen and state (40 scenes: errors, needs-action
  rows, DirectX 12 postponed, App Management help, Restore/Uninstall preview and confirmation, Move to Applications,
  empty "Your games", Steam not found...). Render in a language with `-AppleLanguages "(pt-BR)"`; use
  `GLUON_APP_SUPPORT` / `GLUON_STEAM_SUPPORT` so nothing real is read. `--help`/`-h` print usage; unknown `--options`
  print usage and exit 2 instead of opening the UI.
- **Check Mac.** Rows are two lines (title, then detail) so long translations never clip. Rosetta is shown as "Rosetta
  (Apple's translator)". A footer **Check again** appears while any row needs action or failed; a failed Rosetta install
  explains how to retry. Steam row action: **Download Steam**.
- **DirectX 12.** Unchanged flow; the "Found ... in Downloads" hint wraps instead of truncating; **Details** uses
  `DetailsBox`.
- **Connect.** Cards: "Install into Steam" (recommended) and "Try it without changing Steam" (was "compatibility
  mode"). If Steam is not found, a warning explains it and the primary button stays disabled. The middle area scrolls so
  nothing is pushed off screen.
  "Try it without changing Steam" is offered only when it can work (`SteamSetup.canTryOut`: Steam.app's main binary is
  not signed with the Hardened Runtime, which makes dyld ignore the injection). Otherwise the screen shows the single
  "Install into Steam" path with the line that it can be undone any time. The checkbox says it can be changed later on
  Home.
- **Home.** Status line, Steam card, game tags and toggle all derive from the mode (installed / try-out), the default
  choice and `canTryOut`. The "Use Gluon for all Windows games" checkbox edits the global Steam Play default.
  The choice is saved at once, with no dialog. With Steam closed it is written to config.vdf right away. With Steam open
  (config.vdf cannot be edited then) a note under the helper text says "Takes effect the next time you open Steam from
  Gluon." with a "Restart Steam now" link; the note is derived from config.vdf vs. the saved choice
  (`SteamLibrary.globalDefaultIsGluon`) and disappears once applied. Every "Open Steam" applies the saved choice first,
  in
  both modes; in installed mode with Steam open and the choice pending it asks to quit and reopen Steam. In try-out mode
  a secondary
  "Install into Steam" sits above "Open Steam". If a try-out Steam.app has become stock again (Steam updated itself),
  the Steam card says so and "Install into Steam" is the primary action.
- **Preview.** Cards say "Gluon: not set up / ready to use" and "Steam app: untouched / updated / back to the original".
  The banner explains the change in plain words; the ad hoc signature and registration are under **Details**. Restore
  and
  Uninstall ask for confirmation (`ConfirmDialog`, danger button) that states the consequences; **Return** never
  triggers a destructive action.
- **Progress.** No percentage and no "minutes left" (the duration is unknown). Header shows "Step n of N"; the bar has
  one segment per step and the running segment pulses (static with Reduce Motion). Done/waiting rows show only the
  title; running/failed rows show a detail line. Failure header: "This did not finish. Nothing is broken: you can try
  again."; footer **Try again** (default) and, for installs, **Restore Steam**.
- **App Management help.** Now a modal (`AppManagementDialog`) with numbered steps and **Open System Settings**
  (default)
  / **Close**, instead of an inline banner that overflowed 960x600 in Portuguese.
- **Home.** The heading no longer repeats the version. Cards: "DirectX 12" (Ready / Needs setup / Postponed...) and
  "Steam connection" (Connected / Not connected). Game cards show a "Runs with Gluon" badge (the generic "Gluon" badge
  and
  star are gone). Empty list: icon, "No games yet" and what to do. **Open Steam** is disabled with an explanation when
  Steam cannot be found. "Last checked" is hidden when never checked; the disk-usage line is hidden with no games.
- **Settings.** Sections "In games", "Help", "Remove". Toggles are wired to the launcher through `settings.json` (see
  [CONFIGURATION.md](../CONFIGURATION.md)): **Steam overlay in games**, **Faster multithreading (recommended)**, **Save
  detailed logs
  for bug reports**, each with a one-line explanation. "Changes apply the next time a game starts." (no Steam restart).
- **Keyboard and accessibility.** **Return** = primary action, **Esc** = Back / close dialog. Content behind an open
  dialog is disabled so Return/Esc never reach it. Custom buttons draw a focus ring (`FocusRing`). The gear, minimize
  and
  close buttons have tooltips and accessibility labels. `text.tertiary` was lightened to `#8A90A0` for contrast.
- **App icon.** Original vector mark (`AppIconView` in `ContentView.swift`): a "G" ring, blue to green, whose open end
  releases a glowing particle (a gluon), on a navy tile. `Gluon --icon <png>` renders it at 1024 px (80% tile with a
  soft shadow, Apple template proportions); `build-app.sh` derives all `.iconset` sizes (16 to 512 @1x/@2x) and runs
  `iconutil` to produce `AppIcon.icns`. The same view is the in-app header icon and the Welcome/Move hero.
