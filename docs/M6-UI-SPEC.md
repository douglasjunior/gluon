# M6 UI spec — Gluon.app setup wizard and Manage view

Status: draft (T0, 2026-11-30). Companion to [M6-INSTALLER.md](M6-INSTALLER.md).
Input for T2 (SwiftUI app). English only.

## 0. Research findings and limits

- **Longshot: no public project found.** Searches for "Longshot" recomp/launcher returned nothing
  relevant. Do not cite it as a reference.
- **Hookshot is not an N64 project.** It is a fan-made PC port of the Switch 2 remake of Ocarina of
  Time, built locally from the user's own game files by a separate Windows builder. It is Windows-only,
  so there is no macOS UI to copy.
- **Hookshot setup flow (secondhand):** download the builder from the releases page, point it at the
  game files (a single `.nup` file or unpacked `romfs`/`exefs` folders), pick an install folder and
  language, start the build (10–45 min, about 60 GB free). The launcher shows Play and "Update next to
  Play". The first start after an update rebuilds shaders, with a progress window. Requirements listed:
  64-bit Windows 10/11, Vulkan 1.3 GPU with mesh shaders, 16 GB RAM. These come from third-party
  summaries, not the project README, so treat them as unverified.
- **N64RecompLauncher (SirDiabo):** the README documents a three-step manual install (download, extract,
  run), a .NET 9 prerequisite, and a "Download/Launch" button. It documents **no** first-run wizard,
  no ROM-selection screen, no success or error screens. It is friendly and informal ("Thank you!",
  "Important", "Do not share your Token!").
- **Not found:** no screenshots described in text, no written first-run walkthrough, no error copy.
- **Conclusion:** there is no reliable layout or copy to copy. This spec uses common friendly macOS
  installer patterns (sidebar step rail, one primary button, plain-language copy, "Details"
  disclosure). Everything below is our design, not a reproduction of those apps.

## 1. Global rules

- **Window:** single window, 680 × 480 pt, not resizable below 640 × 440. Title bar hidden text, title
  shown as "Gluon Setup" (wizard) or "Gluon" (Manage). Remember position only.
- **Layout:** left **step rail** (180 pt wide) listing the five steps with state glyphs; right
  **content pane** (fills the rest) with hero title, body, optional list/cards, and a bottom **action
  bar** (secondary left, primary right). Exactly one primary button per screen.
- **Step glyphs:** ○ not started, ● current, ✓ done, ! needs action, ✕ error. Glyph plus text, never
  colour alone.
- **Copy:** short sentences, second person, no jargon in body text. Technical words (DXMT, GPTK,
  enabler, `config.vdf`, Rosetta, TCC, ad-hoc signing) appear only inside a **Details** disclosure
  (collapsed by default, shows the raw log for that step).
- **Button labels:** verbs ("Continue", "Install Rosetta", "Choose file…"). Destructive actions say
  what they undo ("Remove Gluon from Steam").
- **Quit / resume:** the wizard stores the last completed step in the app's support folder; reopening
  resumes there and re-runs every check (state is never trusted from last time).
- **Icons:** SF Symbols only; `checkmark.circle.fill`, `exclamationmark.triangle.fill`,
  `xmark.octagon.fill`, `arrow.down.circle`, `externaldrive`, `gamecontroller`.
- **Dark mode:** system colours only (`.primary`, `.secondary`, `Color(nsColor: .controlBackgroundColor)`,
  accent). Status colours: green/orange/red also paired with glyph and text. No hard-coded backgrounds.
- **Motion:** respect Reduce Motion; progress uses determinate bars where the step knows its size,
  spinner otherwise.

## 2. Screens

### Screen 1 — Welcome
- **Title:** Welcome to Gluon
- **Body:** Gluon lets you play Windows games on your Mac, through Steam. It takes about five minutes.
- **Content:** app icon; three bullet lines: "Your game files stay on your Mac." / "Nothing is
  changed in Steam until you choose." / "Everything can be undone."
- **Primary:** Continue · **Secondary:** none (Quit via ⌘Q)
- **States:** always ready.
- **Backend:** none. On Continue, run `SystemCheck.quick()` in background (no UI yet).
- **Details:** version, build date, licence link (`LICENSE`, `docs/LICENSES.md`).

### Screen 2 — Check your Mac
- **Title:** Checking your Mac
- **Body:** We check a few things Gluon needs. Anything with a Fix button can be fixed here.
- **Content:** checklist, one row per check, each with glyph, label, one-line result, optional button:
  1. Apple silicon (arm64) — "This Mac has an Apple chip." / error: "Gluon needs an Apple chip. Intel
     Macs are not supported yet."
  2. macOS version (13 or later) — error: "Update macOS to continue." (button: Open Software Update)
  3. Rosetta 2 — needed for some Steam helpers. Not installed: "Rosetta is needed for Steam." Button
     **Install Rosetta**, then a standard macOS password prompt.
  4. Steam — found at `/Applications/Steam.app`: "Steam found." Not found: "Install Steam first." Button
     **Open Steam download page** (opens browser; no download by Gluon).
  5. Disk space — ≥ 15 GB free: "Enough space." Else: "You need about 15 GB free. You have X GB."
  6. Gluon location — app is in `/Applications`: "Gluon is in Applications." If run from the DMG or
     translocated: "Move Gluon to Applications first." Button **Move to Applications** (copies, relaunches).
  7. App Management permission (needed to change Steam, checked in Screen 4) — shown as "Later" here.
- **Primary:** Continue (enabled when no blocking failure; checks 1, 2, 6 block; 3, 4, 5 may be
  skipped with a warning "Some features will not work yet.") · **Secondary:** Back
- **States:** *checking* (spinner per row, "Checking…"); *ok* (✓ + result); *needs action* (! + Fix
  button); *error* (✕ + plain reason + fix, Details shows `uname`, `sw_vers`, `df` output).
- **Backend:** `SystemCheck.run()` (arch, sw_vers, `pkgutil`/`/usr/libexec/oah` for Rosetta, Steam
  path, `statfs`), `Rosetta.install()` = `softwareupdate --install-rosetta --agree-to-license`,
  `Steam.locate()`, `Bundle.location`.
- **Details:** raw command output per row.

### Screen 3 — DirectX 12 games (optional)
- **Title:** Some games need one more free download
- **Body:** Many Windows games use DirectX 12. Apple provides the free Game Porting Toolkit for them.
  Gluon can't include it, so you add it yourself. You can skip this and add it later.
- **Content:** two numbered cards.
  1. **Get the toolkit** — button **Open Apple's download page** (opens browser). Caption: "Download
     the Game Porting Toolkit disk image (a .dmg file)."
  2. **Add it to Gluon** — drop zone (dashed border, 360 × 120 pt): "Drop the .dmg here, or choose it."
     Button **Choose file…** (`NSOpenPanel`, filtered to `.dmg`).
- **Primary:** Continue (enabled once import succeeds) · **Secondary:** Back · **Tertiary (text
  button):** Skip for now
- **States:**
  - *waiting*: drop zone idle.
  - *checking* (file dropped): "Checking the file…" with spinner; verifies it is a DMG containing
    the expected GPTK framework.
  - *ok*: ✓ "Game Porting Toolkit added." with version. Continue enabled.
  - *needs action*: "Skip for now" is the only path when nothing is added; caption says games needing
    DirectX 12 will not start.
  - *error* — wrong file: "That file is not the Game Porting Toolkit. Download it from Apple's page
    above." — Details lists the mount contents. Error — copy failed (disk full): "Not enough space to
    add the toolkit." Error — mount failed: "Gluon could not open that file. Try downloading it again."
- **Backend:** `Gptk.importDMG(url)` (same logic as `scripts/import-gptk.sh`: `hdiutil attach -readonly
  -nobrowse`, copy, `hdiutil detach`), `NSWorkspace.open(url)` for Apple's page.
- **Note:** the drop zone also accepts a dragged DMG from Finder; accept only `public.disk-image`.

### Screen 4 — Connect to Steam
- **Title:** How should Gluon run with Steam?
- **Body:** Choose one. You can change this later on the Manage screen. Both options can be undone.
- **Content:** two selectable cards (radio behaviour, keyboard-selectable):
  - **Install into Steam** (recommended) — "Games you add in Steam can use Gluon. Gluon can also be
    the default for Windows-only games." Badge: "Changes Steam."
  - **Just open Steam in compatibility mode** — "Steam opens with Gluon for this session only. Steam
    itself is not changed." Badge: "No changes."
  - Below the selected card, a **What will change** box (always visible, lists exact items, see §3).
  - Checkbox under Install: **Make Gluon the default for Windows-only games** (off by default, one
    line of caption: "Games without a Mac version will use Gluon. You can still pick another tool per
    game.").
- **Primary:** Install into Steam / Open Steam (label follows the selected card) · **Secondary:** Back
- **States:**
  - *needs action* — App Management not granted: banner "Gluon needs permission to change Steam."
    Button **Open System Settings** (deep link to Privacy & Security → App Management), then
    **Check again**.
  - *working* — progress rail with sub-steps (see §3); "Quit Steam?" sheet if Steam is running:
    "Steam must close to make this change. Quit Steam now?" Buttons: **Quit Steam** (primary), **Cancel**.
  - *error* — "Steam could not be changed. Nothing was left half-done." (Gluon rolls back the steps
    it completed.) Button **Try again**, **Restore Steam** (secondary), Details shows the step log.
- **Backend:** `Steam.status()`; on Install: `Steam.quit()` (AppleScript `quit`), `ToolLink.create()`
  (`compatibilitytools.d/gluon_proton` → `Resources/runtime`), `Enabler.install()` (Steam.app
  Info.plist + enabler, ad-hoc re-sign), optional `ConfigVdf.setDefault()`; on compat-mode:
  `Steam.launchWithEnabler(sessionOnly: true)`.

### Screen 5 — Done
- **Title:** You are ready
- **Body:** Gluon is set up. Open Steam and pick a Windows game.
- **Content:** summary card with ✓ per completed step; a "How to play" line:
  - If default enabled: "Nothing else to do. Windows-only games will use Gluon."
  - Otherwise: "Right-click a game → Properties → Compatibility → choose Gluon."
  - Link: **See games that work** (opens the games list from `docs/GAMES.md` in the browser).
- **Primary:** Open Steam · **Secondary:** Finish (closes wizard, opens Manage)
- **States:** always ready; if some steps were skipped, a yellow card lists them with **Fix** buttons
  that jump to the screen.
- **Backend:** `Steam.launch()`; write `setup-complete` marker in the support folder.

## 3. "What will change" preview (Screen 4)

Shown before any change, as a list with a size/impact tag each. Nothing runs until the user presses
the primary button.

| Item | Where | Reversible by |
|---|---|---|
| Compatibility tool link `gluon_proton` | `~/Library/Application Support/Steam/compatibilitytools.d/` | Restore Steam / Uninstall |
| Steam enabler + Info.plist entry | `/Applications/Steam.app` (re-signed ad hoc) | Restore Steam (from backup) |
| Steam Play default (optional) | Steam `config.vdf` | Restore Steam |
| Steam closed during change | — | — |

Progress rail sub-steps while working: "Quitting Steam" → "Linking Gluon" → "Updating Steam" →
"Setting default" (if chosen) → "Starting Steam" (skipped for compat-mode only). Each sub-step ✓ or ✕.

## 4. Manage screen (after setup)

Opened from the Done screen or a **Manage** toolbar button; the sidebar becomes a single list
(no wizard steps). Window 680 × 480.

- **Title:** Gluon
- **Body:** Gluon is set up. Here you can check it or undo changes.
- **Content:** status list (same rows as Screen 2 plus Steam mode and Game Porting Toolkit status),
  and a list of actions, each a row with a button:
  1. **Check everything** — re-runs Screen 2 + 3 checks. Status: "Checking…" / "All good" / "Needs
     attention" with count.
  2. **Run setup steps again** — opens the wizard at a chosen step (menu: Check your Mac, DirectX 12,
     Connect to Steam).
  3. **Change Steam connection** — switch between Install into Steam and compat mode (runs Screen 4).
  4. **Show logs** — opens `~/Library/Logs/Gluon/` in Finder. Also **Copy diagnostics** (copies the
     latest log summary; no personal paths beyond the home folder name).
  5. **Restore Steam** — "Remove Gluon from Steam and put Steam back the way it was." Confirmation
     sheet; destructive button is red; Cancel is default.
  6. **Uninstall Gluon** — "Remove Gluon's files and its Steam changes. Your games are not deleted."
     Confirmation with the same pattern. Final step: "Move Gluon to the Trash to finish." (Gluon does not
     delete itself.)
- **Primary:** none (rows carry their own buttons). **Secondary:** Close.
- **States:** each row shows *checking* / *ok* / *needs action* / *error* (with fix) as in §1.
- **Backend:** `SystemCheck.run()`, `Gptk.status()`, wizard routing, `Steam.restore()` (restores
  backed-up Info.plist and removes tool link, re-signs), `Uninstall.run()` (restore first, then remove
  `Resources/runtime` links and logs), `Logs.reveal()`.

## 5. Error copy rules

- Say what happened, then what to do. "Steam is open. Quit Steam to continue." not "Error 0x3F".
- Never blame the user. Never show raw exit codes outside Details.
- Every error offers one fix button or a clear next action; "Try again" is always present.
- Log every error to `~/Library/Logs/Gluon/setup.log`; Details shows the last 30 lines for that step.

## 6. Accessibility

- **Keyboard:** Tab order follows reading order: step rail (as a list), content, action bar.
  Return = primary, Escape = secondary/Cancel. ⌘. cancels a running step after confirmation.
  Arrow keys move between Connect cards; Space selects.
- **VoiceOver:** step rail items labelled "Step 2 of 5, Check your Mac, needs action". Glyphs marked
  decorative; status conveyed in the label. Progress bars expose value and label. Drop zone
  labelled "Drop zone for the Game Porting Toolkit disk image. Press Choose file to pick one
  instead." Hero titles use the heading trait.
- **Dark mode:** verified in both appearances; contrast ≥ 4.5:1 for body text.
- **Text size:** use Dynamic Type-compatible system fonts; layout must survive ×1.3 without clipping
  (grow the window before truncating; never truncate body text).
- **Colour:** never the only signal; glyph and text always present.
- **Motion:** no autoplaying animation; respect Reduce Motion.

## 7. Layout sketches (ASCII, 680 × 480)

Screen 2 — Check your Mac
```
+--------------------------------------------------------------+
| ( )  Gluon Setup                                             |
+-------------------+------------------------------------------+
| ✓ Welcome         |  Checking your Mac                       |
| ● Check your Mac  |  We check a few things Gluon needs.      |
| ○ DirectX 12      |                                          |
| ○ Connect Steam   |  ✓ Apple chip            This Mac has…   |
| ○ Done            |  ✓ macOS 14.5            Good.           |
|                   |  ! Rosetta 2             [Install Rosetta]|
|                   |  ✓ Steam                 Found.          |
|                   |  ✓ Disk space            182 GB free.    |
|                   |                                          |
|                   |  ▸ Details                               |
|                   |                                          |
|                   |  [ Back ]                 [ Continue ]   |
+-------------------+------------------------------------------+
```

Screen 3 — DirectX 12 (optional)
```
|  ● DirectX 12     |  Some games need one more free download  |
|                   |  Gluon can't include Apple's toolkit…    |
|                   |  1  Get the toolkit   [Open Apple's page]|
|                   |  2  Add it to Gluon                      |
|                   |   ┌ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┐    |
|                   |   Drop the .dmg here, or choose it.      |
|                   |   └ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┘    |
|                   |  Skip for now   [Back]     [Continue]    |
```

Screen 4 — Connect to Steam
```
|  ● Connect Steam  |  How should Gluon run with Steam?        |
|                   |  (•) Install into Steam   [Changes Steam]|
|                   |      [x] Make Gluon the default …        |
|                   |  ( ) Just open Steam…     [No changes]   |
|                   |  What will change: link, enabler, …      |
|                   |  [ Back ]            [ Install into Steam ]|
```

Screen 5 — Done
```
|  ✓ Done           |  You are ready                           |
|                   |  ✓ Checks  ✓ Steam  ✓ Gluon linked       |
|                   |  Right-click a game → Properties…        |
|                   |  See games that work →                   |
|                   |  [ Finish ]              [ Open Steam ]  |
```

## 8. Sources

- [Hookshot project and README, NotRexed/Hookshot](https://github.com/NotRexed/Hookshot): the GitHub
  page returned 404 on fetch; its releases were checked via the mirror below instead.
- [Hookshot v2.0.8 release notes (newreleases.io)](https://newreleases.io/project/github/NotRexed/Hookshot/release/v2.0.8):
  builder download, "Update next to Play", shader rebuild on first start, `HOOKSHOT_KEEP_BUILD_FILES`,
  known GPU issues. Secondhand summary; "Not mentioned" list used for the gaps above.
- [Hookshot v2.0.3 release notes (newreleases.io)](https://newreleases.io/project/github/NotRexed/Hookshot/release/v2.0.3):
  listed in search results; not fetched.
- [Hookshot Ocarina of Time remake PC port (Dsogaming)](https://dsogaming.com/news/the-legend-of-zelda-ocarina-of-time-remake-gets-an-unofficial-pc-port/):
  listed in search results; not fetched. Search summary used for: builder accepts `.nup` or
  `romfs`/`exefs`, 10–45 min build, ~60 GB, 64-bit Windows 10/11, Vulkan 1.3, 16 GB RAM (unverified).
- [SirDiabo/N64RecompLauncher](https://github.com/SirDiabo/N64RecompLauncher): three-step manual
  install, .NET 9 prerequisite, "Download/Launch" button, informal tone; no first-run wizard
  documented.
- [RecompLauncher (Tweaktown)](https://www.tweaktown.com/news/114334/recomplauncher-catalogs-200-plus-fan-made-console-ports-for-windows-linux-and-macos-with-desktop-app-planned/index.html):
  catalogue context only; desktop app not yet out. Used for nothing in the UI spec.
- Search for "Longshot": no relevant project found, nothing used.

## 9. Open questions for the user

1. Is there a reference app for the Gluon wizard the user prefers, since the Longshot/Hookshot
   references did not yield usable setup UX?
2. Confirm "Install into Steam" is the recommended default (plan says so); confirm the 15 GB disk
   threshold (estimate, not measured).
