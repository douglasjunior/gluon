# 0064 — A Mac build that cannot run on this macOS does not count as native

- Status: Proposed
- Date: 2026-12-19

## Context and Problem Statement

With Gluon as Steam's default compatibility tool (app `0`), a game left on the default runs through Gluon only when
Steam's platform check says it does not run natively ([spec](../STEAM-INTEGRATION-SPEC.md#mac-builds-that-cannot-run)).
That check accepts any app with a Mac build, by `common/oslist` or by a `macos` depot. Many Source games (Half-Life 2,
Portal 2, Left 4 Dead 2, Garry's Mod) still ship a 32-bit Mac build, which no macOS since 10.15 runs. Steam knows it:
its app state marks such a game when `common/osextended` names neither `macos64` nor `macosapplesilicon`, and the
library shows the 32-bit notice. But the platform check ignores `osextended`, so Steam launches the Mac build, which
cannot start, and the user has to pick Gluon in each game's Compatibility tab.

## Considered Options

- Make the platform check require that the app's build supports the running macOS, using Steam's own build check
- Read `osextended` from the appinfo in the enabler and apply the rule there
- Use Steam's 32-bit mark exactly as the library shows it
- Have Gluon.app map each affected game to Gluon in `config.vdf`
- Offer the global default to every game, native or not

## Decision Outcome

Chosen option: "Make the platform check require that the app's build supports the running macOS", because it adds
exactly the fact Steam's platform check leaves out, decided by Steam's own code, and every game Steam treats as not
native already follows the global default the way Windows-only games do.

1. A new enabler feature, `native_build_check`, hooks Steam's platform check. Steam asks that check two questions,
   chosen by its third argument: whether the app's build for macOS runs, ignoring compatibility tools (the
   invalid-platform tracking, which decides whether `GetCompatToolForApp` offers the global tool), and whether the app
   runs on the platform of the tool it has, if any (the app state, which gates the launch). The hook changes only the
   first: when Steam's answer is "native", it looks the app up the way the check itself does and returns Steam's build
   check for the running OS type, the function that reads `osextended` for `macos64` and `macosapplesilicon`, called
   with the value of Steam's exported `GetOSType`. Steam's own answer stays when it is "not native" or when the app is
   not found. Changing the second question too made Steam judge the Windows build Gluon runs by the macOS rule, and
   the launch failed with `AppError_29`.
2. Everything is located from the code, with no address in the C: the platform check is the one function the
   invalid-platform tracking (anchored by its log name) calls that reads both `oslist` and `osarch`; the app lookup
   (the app cache's global slot, the list's offset in it, the prepare and find calls) is read from the check's first
   instructions; the build check is the one function that names both OS values, and a caller of Steam's must pass it
   what the lookup's find returned, so the two agree on what an app is. `GetOSType` is taken only from the library
   next to `steamclient.dylib` that exports it. A locator that finds no candidate, or more than one, fails the feature.
   The anchor file (schema 4) holds the strings, the scan windows and the symbol and library names. The feature
   depends on `oslist_override`, which installs the Windows build of a game Steam does not count as native.
3. Steam's 32-bit mark also requires `macos` in `common/oslist`; the hook does not, because the build it judges is the
   one Steam found for this platform, by `oslist` or by depot. That is what brings Garry's Mod (`oslist` of
   `windows,linux`, a `macos` depot) in without a list of games.
4. Gluon.app's game list keeps its rule ([app-ui.md](../design/app-ui.md)): while Gluon is the default, a game with a
   Wine prefix and no other tool runs through Gluon, which is again what Steam does for these games.

Reading `osextended` in the enabler was rejected because it would copy Steam's rule and couple the enabler to the
appinfo key store; mapping games in `config.vdf` needs a list that goes stale and misses new purchases; the global
default for every game would take native 64-bit Mac games away from their Mac build.

### Consequences

- Good: games whose only Mac build is 32-bit run through Gluon when left on the default, and Steam installs their
  Windows build ([the measured ones](../STEAM-INTEGRATION-SPEC.md#mac-builds-that-cannot-run)).
- Good: the rule follows Steam's own data and code, so a game Valve updates to a 64-bit Mac build goes back to it.
- Bad: a native 64-bit Mac game whose appinfo does not declare `osextended` goes to Gluon; Steam's library already
  shows the 32-bit notice for such a game when its `oslist` names `macos`. Choosing a tool, or none, in the game's
  Compatibility tab still decides for that game.
- Bad: one more feature to locate on each Steam build; when it fails, these games run their Mac build again, and Home
  shows the Steam compatibility notice.

## More Information

Measured on build 1797451042. The code shapes are in the spec; the values are in the anchor file and in what
`anchor_probe` prints ([ANCHOR-MAINTENANCE.md](../ANCHOR-MAINTENANCE.md)). Enabler design: [0028](0028-own-enabler.md),
[0058](0058-steam-build-identified-by-steamclient-uuid.md).
