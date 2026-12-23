# 0017 — SwiftUI setup app distributed as a DMG with the runtime bundled

- Status: Accepted (supersedes [0016](0016-cli-setup-wizard.md)); amended by
  [0035](0035-steam-build-data-and-repository-checks.md), [0057](0057-downloaded-runtimes-and-per-game-variant.md)
- Date: 2026-11-30

## Context and Problem Statement

The target user is not a developer. They should download one file, run a friendly setup, and have Windows games running
from Steam, with no Homebrew, Python, cmake or Xcode on their Mac.

## Considered Options

- Keep the CLI and document a source build.
- A native SwiftUI app, `Gluon.app`, in a DMG, with the already built runtime inside.
- A package installer (`.pkg`).

## Decision Outcome

Chosen option: "SwiftUI `Gluon.app` in a DMG". The app (`components/app`, macOS 13+, English and Brazilian Portuguese) is a
step-by-step wizard: check the Mac (Apple Silicon, macOS, Rosetta, Steam, disk space), DirectX 12 (import GPTK, see
[0032](0032-gptk-import-only-no-redistribution.md)), connect to Steam ("Install into Steam", or "Try it without changing Steam"),
then a Home screen. Every Steam change is reversible (Restore Steam, Uninstall) and backed up first.

The runtime lives in `Gluon.app/Contents/Resources/runtime` (`scripts/stage-runtime.sh` makes it relocatable and strips
it, 1.8 GB down to about 790 MB). The Steam tool link points into the bundle, so the app must stay in a stable location: it
refuses to install from the DMG or App Translocation and asks to be moved to `/Applications` first. `scripts/package-app.sh`
builds the DMG (LZMA/ULMO compression, about 150 MB) and verifies it. Releases are built by GitHub Actions
(`release.yml`). Each wizard action is a small unit-tested Swift function rather than a shell-out to developer scripts.

### Consequences

- Good: one download, no developer tools, localized, tested actions, reversible changes.
- Bad: the app is large; the app cannot be moved after setup without re-running it; modifying `Steam.app` needs macOS
  App Management consent.

## More Information

Screen design: [design-language.md](../../.agents/skills/app-ui/references/design-language.md). Build and release: [BUILDING.md](../BUILDING.md). Signing: [0018](0018-ad-hoc-signed-not-notarized.md).
Commits `51ed3c6`, `6801125`, `fb659be`.
