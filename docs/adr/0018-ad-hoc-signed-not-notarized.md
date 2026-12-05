# 0018 — Ad-hoc signed, not notarized

- Status: Superseded by [0023](0023-developer-id-signed-and-notarized.md)
- Date: 2026-11-30

## Context and Problem Statement

macOS Gatekeeper expects downloaded apps to be signed with a Developer ID and notarized. That needs a paid Apple developer
account, which the project does not have.

## Considered Options

- Developer ID signing and notarization (paid account).
- Ad-hoc signing and documented first-launch steps.

## Decision Outcome

Chosen option: "Ad-hoc signing". The DMG includes a "Read me first" note (English and Portuguese) and the README documents
the first launch: drag to Applications, then **Open Anyway** in Privacy & Security, then allow App Management. A quarantined
copy is rejected by `spctl` until then, which is expected. `codesign --verify --deep --strict` is checked at packaging time.
If a Developer ID becomes available, packaging gains `--options runtime` and `notarytool`; that is a user decision.

### Consequences

- Good: no recurring cost; fully reproducible in CI.
- Bad: a security prompt on first launch that frightens some users; macOS 15+ may require **Open Anyway**.

## More Information

[BUILDING.md](../BUILDING.md), [STATUS.md](../STATUS.md) (open decision), [README](../../README.md).
