# 0057 — Downloaded runtimes, one Steam tool and a Wine variant per game

- Status: Amended by [0062](0062-runtimes-and-app-released-separately.md)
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

- `Gluon.app` holds the setup and settings UI and the tool (below). It embeds no runtime and no list of runtimes (it
  gets them from the runtime catalog, below) and can live anywhere.
- `tool/` is the only Steam compatibility tool, `gluon_proton` ("Gluon"): the Swift launcher `gluon`,
  `compatibilitytool.vdf`, `toolmanifest.vdf`, the Steam enabler `lib/libgluon_enabler.dylib` and its anchors
  `share/gluon/anchors`. Everything in it runs on the Mac side and is the same for every variant. Setup copies it from
  `Gluon.app/Contents/Resources/tool`, and `compatibilitytools.d/gluon_proton` links to it.
- `runtimes/<variant>/` is one installed runtime per variant (`cx`, `arm64`): Wine, the graphics backends, lsteamclient,
  the bridge, the overlay shim, Mono, Gecko, GStreamer and fonts. Its `share/gluon/variant` names the variant and
  `share/gluon/runtime-hash` the published hash. An install or update checks the free space first, extracts in a work
  folder next to it (`runtimes/.install-<variant>-*`, which the next install of that variant and Uninstall remove when
  one was left behind) and renames into place.

### Choosing the variant

`VariantResolver` in the launcher is the single owner. The first that applies wins:

1. `GLUON_RUNTIME_ROOT`: an explicit runtime directory (development and `smoke.sh`); its marker names the variant.
2. `GLUON_VARIANT`: a variant name.
3. The user's choice for the game: `variant` in `games/<appid>.json` ([0048](0048-directx-fallback-for-multi-api-games.md)'s
   per-game file), written by the app.
4. The game's quirk: `AppQuirk.variant`.
5. The default chosen at setup: `defaultVariant` in `settings.json`.
6. `cx`.

What a game requires of its runtime is one fact, `RuntimeRequirement`, derived from `D3D12Routing`'s outcome before the
choice: a run whose launch arguments ask for Direct3D 12 (`-dx12` and the like, ADR 0041) requires a D3D12 backend
(`WineVariant.supportsD3D12`; today only `cx`, through D3DMetal), and a game whose `GLUON_D3D11` already names D3DMetal
(its quirk, or the user) requires D3DMetal itself (`supportsD3DMetal`). `WineVariant.satisfies` answers it. When rules 4
to 6 chose a variant that does not satisfy it, the launcher takes the first one that does; an explicit choice (rules 1
to 3) is never overridden, and Gluon.app does not offer such a variant for the game. The launcher records the
requirement in the game's file, so the app resolves the same runtime. If that runtime is not installed, the launcher
stops and Gluon.app asks whether to download it, as for any missing runtime, saying that the game uses DirectX 12 or
runs with D3DMetal. The rules follow the properties, so a game that only needs Direct3D 12 can run on `arm64` once it
has a D3D12 backend, while a game set to D3DMetal still needs `cx`. Direct3D 12 files in the install require nothing:
they route the game to D3DMetal on `cx` and, on `arm64`, leave it on that runtime's own backends, but such an install
often runs another version too (Sniper Elite 4's launcher offers DX11 and DX12, and runs DX11 on `arm64` through DXMT),
so they never override the variant a quirk or the default chose. A game that has only Direct3D 12 and fails there gets
the failed-run offer of the other runtime.

The launcher then works on `runtimes/<variant>/` exactly as it worked on its own directory before. Translation (Rosetta
or FEX), D3DMetal support and the Windows architecture directories are properties of `WineVariant`; `GLUON_ARCH` is
gone. When the resolved runtime is not installed, the launcher prints why and opens Gluon.app, which offers the
download.

### One prefix per variant

`compatdata/<appid>/pfx` is always the prefix of the variant that runs, so Steam Cloud keeps working; `pfx/.gluon-variant`
names its variant. `cx` is the base variant, and by definition a prefix without the marker is `cx`'s. The prefixes of
other variants are parked as `pfx.<variant>`. `PrefixSlots` is the single owner of the swap, and every step leaves
each prefix whole under one name: a new prefix is put together with its marker as `pfx.new` and renamed to `pfx`, so no
prefix is ever active without its marker. Before a run whose variant differs from the active prefix, it marks the
incoming prefix (`pfx.<variant>`, or a new one) with `.gluon-carry-from` naming the outgoing variant, parks `pfx` and
renames the incoming prefix to `pfx`. After the profile layout is in place, whenever that mark is there, it moves the
user's Documents, Saved Games and AppData from the parked prefix with `ProfileMerge.mergeNewer` (the newer file wins),
so saves follow the active prefix instead of existing twice, and removes the mark once every folder moved; a launch
that stops before that leaves the mark for the next one. A parked prefix without a profile ends the carry with a
notice. The DXMT shader cache and the GStreamer registry are kept per variant. Data a game keeps elsewhere in the
prefix (registry, `ProgramData`) stays with the old prefix, so the app warns before a switch that progress of a game
without Steam Cloud can be lost.

### After a game closes early

The offer Gluon.app makes after an early exit ([0048](0048-directx-fallback-for-multi-api-games.md)) becomes one
mechanism with two remedies, decided by one pure policy in the launcher, one offer at a time: the game's lower DirectX
path first (it keeps the prefix; not for a run whose launch arguments ask for Direct3D 12), else the other variant, when
that variant runs on this macOS and satisfies the game's `RuntimeRequirement`, the game's Direct3D generations are
known, the variant that failed was not the user's explicit choice, and the user did not decline that offer before. The
policy runs on the game's file as it is when the game ends, so answers given during the run count. Accepting the variant
goes through the same switch as the Home picker. This is how a game that needs `arm64` is found without a list of games
or guesses about its DRM: some DRM needs the x86 debug registers, which only `arm64` gives a game, and Denuvo is one
such DRM in some games, but Denuvo alone does not mean it (Hogwarts Legacy uses Denuvo and runs on `cx`), and nothing in
the executable says whether a game uses the registers. Gluon does not detect DRM; the app's "Needed by some DRM, such as
Denuvo" says no more than that. Quirks keep the variant of games already known to need one.

### A runtime in use

A runtime must not change under a running game. The launcher holds a shared `flock` on
`runtimes/<variant>/.gluon-in-use` (`RuntimeLock`, owned by GluonKit and used by both sides) for the whole
`waitforexitandrun` run. Gluon.app's install,
update and removal take it exclusively without waiting: while a game holds it, the app refuses and says to close the
game first; while the app holds it, a game that starts stops with a `gluon:` line. The kernel drops a lock with its
process, so a crash leaves nothing locked.

### Publishing and downloading

- `scripts/build.sh --variant=<variant>` builds `dist/runtimes/<variant>`; `scripts/build-tool.sh` builds `dist/tool`.
- Each variant has its own content hash (`runtime-hash.sh --variant`) over its own inputs, published as the GitHub
  pre-release `runtime-<variant>-<hash12>` with `gluon-runtime-<variant>-<hash>.tar.xz`, its `.sha256` and its SBOM
  ([0021](0021-content-addressed-prebuilt-runtime.md), now per variant). The archive is xz because macOS's own `tar`
  reads it: its libarchive has no zstd and would need a `zstd` program most Macs do not have.
- CI builds a runtime without secrets, then signs every Mach-O of it with Developer ID and the hardened runtime, and
  notarizes it before packing ([0023](0023-developer-id-signed-and-notarized.md), now covering runtimes). Only the Wine
  loaders (`bin/wine`, `lib/wine/*-unix/wine`) get entitlements, `Runtime.entitlements`: `disable-executable-page-protection`
  (Windows code is mapped as writable and executable memory; it also permits what `allow-jit` and
  `allow-unsigned-executable-memory` do), `disable-library-validation` and `allow-dyld-environment-variables`. The
  `arm64` `wine.app` (bundle id `io.github.douglasjunior.gluon.wine`) has its own entitlements and provisioning profile,
  and the tool's launcher `Launcher.entitlements` (the last two). A runtime is published only when signed and
  notarized; the signing and packing scripts and `Runtime.entitlements` are inputs of the hash.
- Setup asks the user for a default variant and downloads it from the runtime catalog (below); the app downloads
  another variant when the user chooses it for a game or in Settings. A default chosen in Settings becomes the default only once
  its runtime is installed. A failed download says which of its causes it was (no space, the network, a damaged
  archive, an archive that does not unpack), since each has its own remedy.

### The runtime catalog

`Gluon.app` always installs the latest runtimes, without an app release for each one, from a signed catalog that CI on
`main` publishes:

- **Where:** the assets `runtimes.json` and `runtimes.json.sig` of the pre-release with the fixed tag
  `runtime-catalog`, at stable URLs (`RuntimeCatalogLoader.publishedCatalog`). `runtimes.json` has its own `format`,
  a `sequence` that only grows, and per variant the latest runtime only: hash, URL, SHA-256, size and `runtimeFormat`,
  the runtime format it was built with.
- **Who publishes it:** the `catalog` job of `runtime.yml`, only for a push to `main` and only when both variants are
  published for that commit's hashes. Never a branch, a pull request, a manual run or a release, even one that
  publishes runtimes: the catalog is what every installed Gluon downloads next, so only code reviewed into `main` may
  define it, and a catalog from elsewhere would carry a sequence that `main`'s next catalog could not undo. The
  sequence is the commit's time, so it follows `main`'s history and a rerun publishes the same catalog; the job never
  replaces a catalog of a higher sequence.
- **When the app reads it:** at launch and on Home's "Check for updates". It keeps the last verified catalog with its
  signature in `runtime-catalog/` of its data folder, for use offline, and verifies that copy again whenever it reads
  it. Without the network and without a cached catalog, setup and Settings say that the runtimes could not be fetched,
  with a retry.

Trust has three layers, each a reason to refuse that leaves the installed runtime as it is:

1. **Signature.** `runtimes.json.sig` is a detached Ed25519 signature over the exact bytes of `runtimes.json`, checked
   with the public key built into the app (`CatalogPublicKey.embedded`, its one owner; a Swift constant rather than an
   `Info.plist` value, so the tests and `gluon-setup` see the same key and no build step can drop it). CI signs with
   the private half, a repository secret, through `scripts/sign-catalog.sh` (CryptoKit, run by `swift`), and checks the
   result against the embedded key before it uploads. Rotating the key means a new app release: installed apps trust
   only their own key and keep their cached catalog until they are updated.
2. **Rollback.** The app keeps the highest `sequence` it ever accepted and refuses a catalog with a lower one, so an
   old catalog served again (with its old, valid signature) cannot bring back an old runtime. The same sequence is
   accepted: it is the same catalog fetched again.
3. **The runtime itself.** The archive must match the catalog's size and SHA-256 before it is unpacked. After
   unpacking, before the swap, its Wine loaders (`bin/wine`, `lib/wine/*-unix/wine`) and the `arm64` `wine.app` must
   satisfy `codesign --verify --strict --check-notarization` against the requirement
   `anchor apple generic and certificate leaf[subject.OU] = "<team>" and notarized`, and `wine.app`, a bundle, must
   also pass `spctl --assess --type execute` (Gatekeeper assesses apps only: it answers "does not seem to be an app"
   for a bare executable, which is why the loaders' notarization is part of the code requirement). `<team>` is the
   Apple team of the identity that signed the app, which `build-app.sh` writes into `Info.plist`
   (`GluonRuntimeTeamIdentifier`), so the identity is its one owner. The tools run by absolute path with a fixed
   `PATH`. A development build signed ad hoc has no team and installs no downloaded runtime; runtimes linked by
   `gluon-setup install` are not checked.

**Runtime format.** `RUNTIME_FORMAT` in `scripts/runtime-hash.sh` and `RuntimeMarker.format` in the launcher are the
same number, one owner per side, checked by `scripts/lint.sh`. The app installs only a runtime of its own format. One of
a newer format means the runtime needs a newer Gluon: the app keeps the installed runtime and says "A newer runtime
needs the latest Gluon. Update Gluon to get it." in Settings and wherever a download would start, and downloads
nothing, also on a first install. One of an older format never comes from `main`, whose catalog names the runtimes of
the same commit as the newest app; the app treats it as unusable and says so.

**Development.** `GLUON_RUNTIME_CATALOG` names a local catalog that the app reads instead; its `.sig` next to it is
still checked, against the embedded key or `GLUON_RUNTIME_CATALOG_KEY`. A local catalog is neither cached nor counted
for rollback protection, so it never changes what the published catalog must beat.

Wine Gecko ships in every runtime, per [0043](0043-ship-wine-gecko.md).

### Consequences

- Good: one Steam tool; the variant is a per-game setting next to the DirectX choice, with a per-game default from quirks.
- Good: a small DMG; the app can be moved; each runtime is versioned, signed and verified on its own.
- Good: installed apps get each new runtime from `main` without an app release, and trust it only through the
  catalog's signature, its sequence and the runtime's own Developer ID signature and notarization.
- Bad: a new runtime format or a new catalog key reaches users only with a new Gluon; until they update, they keep the
  runtimes they have.
- Bad: a development build signed ad hoc cannot install downloaded runtimes; it uses runtimes built from source.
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
