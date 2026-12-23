# Gluon.app UI design: language, navigation and rules

Design reference for the setup app (`components/app`). The decision to ship a SwiftUI app in a DMG is recorded in
[ADR 0017](../../../../docs/adr/0017-swiftui-setup-app-distributed-as-dmg.md). Section 3, the screens, is
[screens.md](screens.md#3-screens).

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
  the runtimes ([ADR 0057](../../../../docs/adr/0057-downloaded-runtimes-and-per-game-variant.md)), so nothing points into the app.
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
