# 0023 — Developer ID signed and notarized

- Status: Amended by [0057](0057-downloaded-runtimes-and-per-game-variant.md)
- Date: 2026-12-05

## Context and Problem Statement

[ADR 0018](0018-ad-hoc-signed-not-notarized.md) shipped Gluon ad-hoc signed because the project had no paid Apple developer
account. Users had to find **Open Anyway** in Privacy & Security, which frightens some of them and is easy to miss. The
maintainer now has a paid account and a Developer ID Application certificate. Notarization requires the hardened runtime,
and Gluon's runtime does things the hardened runtime forbids by default: Wine maps Windows code as writable and executable
memory, the launcher sets `DYLD_FALLBACK_*` for Wine, and Wine loads libraries signed by other teams (Valve's overlay, the
D3DMetal the user imported).

## Considered Options

- Keep ad-hoc signing (0018).
- Developer ID signing, notarizing the app (as a zip) and the DMG separately.
- Developer ID signing, notarizing the DMG once.

## Decision Outcome

Chosen option: "Developer ID signing, notarizing the DMG once". Every Mach-O file is signed with the identity, a secure
timestamp and the hardened runtime. The DMG is signed, submitted with `notarytool --wait` and stapled. One upload of about
150 MB covers everything inside it, and Gatekeeper looks up the ticket of the app online once the user drags it out of the
DMG. A separate app zip would be a second upload for no gain. Signing and notarization are optional: without an identity (a
local build, a fork without the secrets) the build is ad hoc as in 0018, and `GLUON_REQUIRE_SIGNING=1`, set by the release
workflow when the certificate secret exists, turns a missing identity or credentials into an error. Details:
[RELEASING.md](../RELEASING.md).

Entitlements, in two files under `components/app`:

- `Runtime.entitlements`, for every Mach-O of the bundled runtime: `allow-jit`, `allow-unsigned-executable-memory` and
  `disable-executable-page-protection` (Wine maps Windows code as writable and executable memory),
  `allow-dyld-environment-variables` (the launcher passes `DYLD_FALLBACK_*` to Wine) and `disable-library-validation` (Wine
  loads libraries of other teams). A runtime copy signed with Developer ID, the hardened runtime and these entitlements
  passes `scripts/smoke.sh` (`wine ver`, D3D11 via DXMT, D3D12 via D3DMetal).
- `Gluon.entitlements`, for the app executable: `automation.apple-events`, because it asks Steam to quit and reopen.

### Consequences

- Good: no **Open Anyway** step; macOS only asks to confirm opening an app downloaded from the internet. The signature has a
  Team ID.
- Bad: signing secrets live in CI. Release builds are slower by the notarization upload of about 150 MB and Apple's queue.
  The runtime needs broad entitlements because of Wine, which weakens the hardened runtime for those processes. The
  certificate expires after five years and must be renewed.
- Neutral: ad-hoc local builds remain possible and are the default of `build-app.sh` and `package-app.sh` without an identity.
  Releases up to 0.1.5 are ad hoc.

## More Information

Supersedes [0018](0018-ad-hoc-signed-not-notarized.md). [RELEASING.md](../RELEASING.md),
[BUILDING.md](../BUILDING.md#ci-and-releases), [STATUS.md](../STATUS.md).
