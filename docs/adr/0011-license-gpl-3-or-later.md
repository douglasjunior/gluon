# 0011 — License: GPL-3.0-or-later, bundled components keep theirs

- Status: Amended by [0033](0033-lsteamclient-redistribution-and-licensing.md)
- Date: 2026-11-29

## Context and Problem Statement

Gluon combines components under LGPL-2.1+ (Wine, DXMT, vkd3d-proton), zlib (DXVK), MIT (Mesa/KosmicKrisp), BSD-3-Clause
(Proton launcher code) and GPL-3.0. Which license should Gluon's own code carry?

## Considered Options

- A permissive license (MIT/BSD).
- GPL-3.0-or-later.

## Decision Outcome

Chosen option: "GPL-3.0-or-later", because some of the components it built on are GPL-3.0 and copyleft keeps
improvements open. GPLv3 is compatible with all the other licenses involved. Components are shipped as separate
binaries, so each keeps its own license. The app and the DMG carry `LICENSE`, `LICENSES.md` and a source offer
(`SOURCE.txt`) for the LGPL components.

### Consequences

- Good: no license conflict with the GPL-3.0 components; copyleft keeps improvements open.
- Bad: contributors must accept GPL terms; Valve's Steamworks code (lsteamclient) cannot be committed or shipped and is
  built locally from source.

## More Information

[LICENSES.md](../LICENSES.md), [LICENSE](../../LICENSE).
