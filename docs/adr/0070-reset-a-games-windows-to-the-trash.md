# 0070 — Resetting a game's Windows moves its prefixes to the Trash

- Status: Proposed
- Date: 2026-12-20

## Context and Problem Statement

A game's Wine prefix (its "Windows") keeps the game's local saves and settings and what its launcher installed. When a
prefix is broken, or when the user wants Steam Cloud to bring the saves back, the only way to start over was to find
`compatdata/<appid>/pfx` in Finder. Gluon.app should offer it on the game's card, without losing anything for good.

## Considered Options

- Delete the prefix: unrecoverable, and a mistaken click loses saves a game does not keep in Steam Cloud.
- Move the prefix to the Trash (`FileManager.trashItem`), keeping everything else (chosen).
- Reset also Gluon's per-game state and caches: they do not depend on the prefix (below), so a reset would only cost
  the user's choices and the shader cache.

## Decision Outcome

Chosen option: "move to the Trash", because it is the one reset the user can undo, and the next Steam start builds a
new prefix from nothing exactly as on the first run (`PrefixSetup`), which is also what makes Steam sync the saves.

- **What moves:** `compatdata/<appid>/pfx` and the other variants' parked `pfx.<variant>` and a half-made `pfx.new`
  (ADR 0057): a reset that left a parked prefix would bring the old Windows back when the game's variant changes. The
  parked ones move first, so a failure part-way leaves the active prefix whole. The reset stops there and says what had
  already moved (`PrefixResetFailure`).
- **What stays:** the rest of Steam's `compatdata/<appid>` folder (Steam's own files); `games/<appid>.json` (the
  user's runtime and DirectX choices, declined suggestions, and what the launcher learned from the game's install, none
  of it from the prefix); the caches in `~/Library/Caches/gluon` (the D3D12 scan of the install, DXMT's shader cache,
  which is valid for any prefix and costly to rebuild, and the FEX options generated from the quirk table at each
  start); the game's install folder and Steam's files.
- **When:** only for a game with a prefix, and refused while a Wine server runs in it (`GamePrefix.hasLiveServer`) or
  Gluon.app has a program of the game open: the game or one of its programs is open, and a prefix moved under a server
  breaks it. The check is made again when the user confirms.
- **Confirmation** in plain words: local saves, settings and programs installed in the game's Windows are removed; it
  goes to the Trash; games with Steam Cloud get their saves from the cloud on the next start.

### Consequences

- Good: a broken prefix, or a wish to re-sync from the cloud, is one click that can be undone from the Trash.
- Good: no new state; the decision (`PrefixResetDecision`) is pure and the move (`PrefixReset`) takes the trashing as
  an injected function, so tests never touch the real Trash.
- Bad: a game that keeps saves only inside its prefix and not in Steam Cloud loses them from the game's point of view
  until the user restores the folder from the Trash.
- Bad: the Trash holds the old prefix, which can be large, until the user empties it.

## More Information

[CONFIGURATION.md](../CONFIGURATION.md#reset-a-games-windows), [ADR 0057](0057-downloaded-runtimes-and-per-game-variant.md),
[ADR 0069](0069-open-another-program-in-a-games-windows.md) (the same prefix probe).
