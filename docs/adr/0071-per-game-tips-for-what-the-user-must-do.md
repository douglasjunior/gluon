# 0071 — Per-game tips for what only the user can do

- Status: Proposed
- Date: 2026-12-20

## Context and Problem Statement

Some games need something Gluon cannot do for the user: GTA V must stay in windowed mode, because in fullscreen its
picture goes black. A person who just installed Gluon does not know it, finds a black screen and may give up on the
tool. Until now such knowledge lived in STATUS.md and GAMES.md, which that person does not read, or in a launch option
the user had to type (which GTA V's `-nobattleye` was, until it became a quirk).

## Considered Options

- Put every such rule in the docs only.
- Show a message in the game's window or block the start until the user answers: Gluon owns no window of the game, and
  a start that waits for a click is worse than the black screen it warns about.
- Tips as data in the quirk table, recorded by the launcher at the game's start, shown by Gluon.app in a sheet and
  always on the game's card in Home (chosen).

## Decision Outcome

Chosen option: "tips in the quirk table".

- **What a tip is for.** Only what the user must do themselves. Everything Gluon can do for them belongs in the game's
  quirk (environment, runtime, FEX options, game switches such as `-nobattleye`, ADR 0012, 0066), never in a tip.
- **The data.** `AppQuirk.tips`: a stable `id` and the English text. The text is also the key the app localizes it by,
  as every other string of the app (`L(text)`, pt-BR in `Localizable.strings`), so the table holds no second
  translation mechanism and a translation is one line in the file translators already edit. A test in the app fails
  when a tip in the table has no pt-BR line. A dismissal is recorded by `id`, so rewording a tip keeps it dismissed
  and a new tip for the game is shown again.
- **At the game's start** (`waitforexitandrun`, quirks on) the launcher writes the ids of the tips the user has not
  dismissed into `games/<appid>.json` (`pendingTips`, a launcher field like `pendingRuntime`) and asks `open -g -b` to
  start or tell Gluon.app, as for a failed run. It writes a file and starts a process that returns at once; the game
  starts regardless and its window keeps the focus until Gluon.app brings itself forward, as for the other offers.
- **In Gluon.app** a pending tips offer is one more `GameOffer`: shown once per run of the app in a sheet with the game's
  name and the tips. "Got it, don't show again" records them as dismissed (`dismissedTips`, the app's field) and clears
  them from the pending ones. Closing the sheet any other way keeps them pending, so they come back the next time the
  app runs or the game starts with the app closed.
- **On Home** a game that has tips shows a "Show tips" button on its card, which opens a dialog listing all of the
  game's tips, dismissed or not, to read, with a Close button. They are not listed inline: a card already carries the
  runtime, programs and reset options.

The first tips are GTA V's (271590): keep the game windowed, and choose "Enable Cloud Saves" when the Rockstar
launcher asks (it asks only while `Documents/Rockstar Games/GTA V/Profiles` is empty; otherwise "Reset this game's
Windows" on Home brings the question back). A tip added later is shown once at the next start even to a user who
dismissed the earlier ones, because the dismissal is per id.

### Consequences

- Good: the first start of a game shows what a new user would not know, without ever blocking the game.
- Good: adding a tip is one table entry and one translation line, with the same review as a quirk.
- Bad: the sheet appears while the game is starting, possibly behind or over its window; the game's own window is not
  paused for it.
- Bad: with the app already running, a second start after the sheet was closed (not dismissed) shows nothing until the
  app runs again, like the other offers.
- Bad: tip texts are English keys: changing a text means changing its translation key.

## More Information

[CONFIGURATION.md](../CONFIGURATION.md#per-game-tips), [ADR 0012](0012-per-game-quirks-and-automatic-d3d12-detection.md),
[ADR 0069](0069-open-another-program-in-a-games-windows.md).
