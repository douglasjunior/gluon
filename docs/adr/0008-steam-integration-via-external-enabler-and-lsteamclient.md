# 0008 — Steam integration with an external enabler, lsteamclient and a bridge

- Status: Superseded by [0026](0026-own-lsteamclient-patches.md) and [0028](0028-own-enabler.md)
- Date: 2026-11-29

## Context and Problem Statement

The macOS Steam client does not offer Steam Play for Windows games, and Steamworks inside Wine needs a `steamclient`
that talks to the real client. How does Gluon appear in Steam's compatibility picker, and how do games reach Steamworks?

## Considered Options

- Write an enabler and a Steamworks bridge from scratch.
- Adapt an existing open-source enabler dylib and use Proton's `lsteamclient`, with a small helper process.

## Decision Outcome

Chosen option: "Adapt an existing enabler". The enabler (`libgluon_enabler.dylib`, built from an external submodule and
Dobby) makes `Steam.app` enable Steam Play and list tools found in
`~/Library/Application Support/Steam/compatibilitytools.d/`. `Steam.app` ships with the Hardened Runtime, so `dyld`
ignores `DYLD_INSERT_LIBRARIES` on the unmodified bundle: `install-steam.sh` and the app back up `Info.plist`, install
the enabler and ad-hoc re-sign Steam, all reversibly. The app also offers a non-modifying "open Steam in compatibility
mode".

`lsteamclient` (Proton code, fetched and built locally by a script of that submodule, because the Steamworks SDK license
forbids redistribution) is installed as builtin `steamclient`. The Proton `steam_helper` idea becomes
`gluon_bridge.exe`, which registers a live `ActiveProcess` pid; `steam.exe` itself is not built. Small compat helpers
(`components/lsteamclient-compat`) provide string functions missing under Wine's `-DWINE_NO_INLINE_STRING`.

### Consequences

- Good: works through the stock macOS Steam client; reuses well-tested code.
- Bad: Gluon depends on Steam's internals and on another project's code; changing `Steam.app` needs macOS "App
  Management" consent, and a Steam update can undo the modification.

## More Information

[ARCHITECTURE.md](../ARCHITECTURE.md), [LICENSES.md](../LICENSES.md). Naming of the tool id:
[0013](0013-internal-tool-id-gluon-proton.md).
