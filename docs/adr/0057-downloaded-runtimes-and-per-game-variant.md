# 0057 — Downloaded runtimes, one Steam tool and a Wine variant per game

- Status: Proposed
- Date: 2026-12-14

## Context and Problem Statement

Gluon now has two Wine variants that suit different games: `cx` (CodeWeavers' Wine, x86_64 under Rosetta 2, with
D3DMetal for D3D12) and `arm64` (WineHQ ARM64EC with FEX, [0056](0056-native-arm64-variant-with-fex.md)). Each
variant is a full runtime of about 1–2 GB. Embedding one in `Gluon.app` ([0017](0017-swiftui-setup-app-distributed-as-dmg.md))
leaves no room for the other, and one Steam compatibility tool per variant makes the user pick Wine builds in Steam's
Properties dialog. Steam Cloud only maps saves inside `compatdata/<appid>/pfx`, and a prefix created by one variant
does not run under the other (different Windows architecture directories and profile names).

## Considered Options

- One Steam tool per variant, each runtime embedded in or shipped next to `Gluon.app`
- One Steam tool whose launcher picks the variant per game, runtimes downloaded on demand
- Keep `cx` embedded and download only `arm64`

## Decision Outcome

Chosen option: "One Steam tool whose launcher picks the variant per game, runtimes downloaded on demand", because the
user changes the variant in Gluon instead of Steam, no runtime is privileged, and the app no longer needs a fixed
location.

### Layers on the user's Mac

All paths are under Gluon's data folder, `~/Library/Application Support/gluon` (`GLUON_APP_SUPPORT` overrides it).

- `Gluon.app` holds the setup and settings UI, the tool (below) and `runtimes.json`. It embeds no runtime and can live
  anywhere.
- `tool/` is the only Steam compatibility tool, `gluon_proton` ("Gluon"): the Swift launcher `gluon`,
  `compatibilitytool.vdf`, `toolmanifest.vdf`, the Steam enabler `lib/libgluon_enabler.dylib` and its anchors
  `share/gluon/anchors`. Everything in it runs on the Mac side and is the same for every variant. Setup copies it from
  `Gluon.app/Contents/Resources/tool`, and `compatibilitytools.d/gluon_proton` links to it.
- `runtimes/<variant>/` is one installed runtime per variant (`cx`, `arm64`): Wine, the graphics backends, lsteamclient,
  the bridge, the overlay shim, Mono, Gecko, GStreamer and fonts. Its `share/gluon/variant` names the variant and
  `share/gluon/runtime-hash` the published hash. An install or update extracts next to it and renames into place.

### Choosing the variant

`VariantResolver` in the launcher is the single owner. The first that applies wins:

1. `GLUON_RUNTIME_ROOT`: an explicit runtime directory (development and `smoke.sh`); its marker names the variant.
2. `GLUON_VARIANT`: a variant name.
3. The user's choice for the game: `variant` in `games/<appid>.json` ([0048](0048-directx-fallback-for-multi-api-games.md)'s
   per-game file), written by the app.
4. The game's quirk: `AppQuirk.variant`.
5. The default chosen at setup: `defaultVariant` in `settings.json`.
6. `cx`.

A game the launcher identifies as Direct3D 12 needs a variant with a D3D12 backend (`WineVariant.supportsD3D12`;
today only `cx`, through D3DMetal). When rules 4 to 6 chose one without it, the launcher takes one that has it; an
explicit choice (rules 1 to 3) is never overridden, and Gluon.app does not offer a variant without D3D12 for such a
game. If that runtime is not installed, the launcher stops and Gluon.app asks whether to download it, as for any
missing runtime, saying that DirectX 12 needs it. The rule follows the property, so it ends by itself when `arm64` has a
D3D12 backend.

The launcher then works on `runtimes/<variant>/` exactly as it worked on its own directory before. Translation (Rosetta
or FEX), D3DMetal support and the Windows architecture directories are properties of `WineVariant`; `GLUON_ARCH` is
gone. When the resolved runtime is not installed, the launcher prints why and opens Gluon.app, which offers the
download.

### One prefix per variant

`compatdata/<appid>/pfx` is always the prefix of the variant that runs, so Steam Cloud keeps working; `pfx/.gluon-variant`
names its variant (a prefix without it is `cx`). The prefixes of other variants are parked as `pfx.<variant>`.
`PrefixSlots` is the single owner of the swap: before a run whose variant differs from the active prefix, it parks `pfx`,
moves `pfx.<variant>` back (or lets Wine create a new prefix), and after the profile layout is in place moves the
user's Documents, Saved Games and AppData from the parked prefix with `ProfileMerge.mergeNewer` (the newer file wins), so
saves follow the active prefix instead of existing twice. The DXMT shader cache
and the GStreamer registry are kept per variant. Data a game keeps elsewhere in the prefix (registry, `ProgramData`)
stays with the old prefix, so the app warns before a switch that progress of a game without Steam Cloud can be lost.

### After a game closes early

The offer Gluon.app makes after an early exit ([0048](0048-directx-fallback-for-multi-api-games.md)) becomes one
mechanism with two remedies, decided by one pure policy in the launcher, one offer at a time: the game's lower DirectX
path first (it keeps the prefix), else the other variant, when that variant runs on this macOS and supports the game's
DirectX generation, the variant that failed was not the user's explicit choice, and the user did not decline that
offer before. Accepting the variant goes through the same switch as the Home picker. This is how a game that needs
`arm64` is found without a list of games or guesses about its DRM: Denuvo alone does not mean it (Hogwarts Legacy uses
Denuvo and runs on `cx`), and nothing in the executable says whether it uses the x86 debug registers. Quirks keep the
variant of games already known to need one.

### Publishing and downloading

- `scripts/build.sh --variant=<variant>` builds `dist/runtimes/<variant>`; `scripts/build-tool.sh` builds `dist/tool`.
- Each variant has its own content hash (`runtime-hash.sh --variant`) over its own inputs, published as the GitHub
  pre-release `runtime-<variant>-<hash12>` with `gluon-runtime-<variant>-<hash>.tar.xz`, its `.sha256` and its SBOM
  ([0021](0021-content-addressed-prebuilt-runtime.md), now per variant). The archive is xz because macOS's own `tar`
  reads it: its libarchive has no zstd and would need a `zstd` program most Macs do not have.
- CI signs every Mach-O of a runtime with Developer ID and `Runtime.entitlements`, signs the `arm64` `wine.app`
  (bundle id `io.github.douglasjunior.gluon.wine`) with its own entitlements and provisioning profile, and notarizes the
  runtime before packing it ([0023](0023-developer-id-signed-and-notarized.md), now covering runtimes).
- The release writes `runtimes.json` (variant, hash, URL, SHA-256, size) into `Gluon.app`. Setup asks the user for a
  default variant and downloads it; the app downloads another variant when the user chooses it for a game or in
  Settings, and verifies size and SHA-256 before installing.

Wine Gecko ships in every runtime, per [0043](0043-ship-wine-gecko.md). The upstream Wine 11 variant and its
`gluon_proton_wine11` tool are removed; `arm64` is the WineHQ-based variant.

### Consequences

- Good: one Steam tool; the variant is a per-game setting next to the DirectX choice, with a per-game default from quirks.
- Good: a small DMG; the app can be moved; each runtime is versioned, signed and verified on its own.
- Good: saves move with the variant, and Steam Cloud keeps seeing the active prefix.
- Bad: setup needs the network, and switching to a variant that is not installed waits for its download.
- Bad: a parked prefix keeps the rest of the game's Windows install on disk until the user removes it.
- Bad: installs made before this ADR are not migrated; setup registers the new layout over them
  ([0036](0036-no-migration-from-pre-release-installs.md)).

## More Information

- Amends [0048](0048-directx-fallback-for-multi-api-games.md): the failed-run offer also suggests the other variant.
- Supersedes the embedded runtime of [0017](0017-swiftui-setup-app-distributed-as-dmg.md) and its move-to-Applications
  requirement; amends [0021](0021-content-addressed-prebuilt-runtime.md) and
  [0023](0023-developer-id-signed-and-notarized.md).
- Steam Cloud path mapping: [0013](0013-internal-tool-id-gluon-proton.md). Profile layout: [0014](0014-prefix-profile-layout-and-steam-registry-keys.md).
