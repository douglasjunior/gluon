# `lsteamclient` on macOS

Measured on the Steam build and machine that [steam-client.md](../../steam-enabler/references/steam-client.md) names, unless a line says otherwise.

## `lsteamclient`

Gluon builds Proton's `lsteamclient` at a pinned commit (`sbom.cdx.json`) with its own patch series, one behavior per
patch; each patch says what it changes and why, and [patches/lsteamclient/README.md](../../../../patches/lsteamclient/README.md)
explains how to rebase it. The facts about the macOS client that the series relies on:

- `steamclient.dylib` does not export `Steam_IsKnownInterface` or `Steam_NotifyMissingInterface`.
- 64-bit games load `steamclient64.dll`.
- Games and their DRM open and check the DLL that `ActiveProcess\SteamClientDll` (32-bit) and `SteamClientDll64`
  name, so it is Valve's real file, with lsteamclient running behind it
  ([ADR 0040](../../../../docs/adr/0040-valve-steamclient-native-image-with-lsteamclient-trampolines.md)).
- macOS has no X11 keysym table for Steam Input's keycode conversion.
- The client exports `SteamNetworkingSocketsSerialized` versions 001 to 005, while Proton (checked on
  `experimental_10.0`, `experimental_11.0` and `bleeding-edge` on 2026-12-06) wraps only 002 and 003. Version 005 has 11
  vtable slots: 0 to 7 match 003, then `GetSTUNServer`, `AllowDirectConnectToPeer` and `BeginAsyncRequestFakeIP`
  (measured on the x86_64 slice with `lldb` and `strings`).
- On macOS Steam does not inject its overlay into the game, with or without Steamworks: it passes the libraries as
  `STEAM_DYLD_INSERT_LIBRARIES` and leaves loading them to the compatibility tool (see "Overlay loading"). Only
  `GameOverlayActivated_t` (callback 331), which `lsteamclient` forwards to the shim, reports when the overlay opens.
- A game asking for an interface version `lsteamclient` does not wrap is reported once per process on stderr
  (`gluon: steam: missing interface <name> (appid <id>)`) and as a status-file line, ignoring write errors so the game
  is never affected.
