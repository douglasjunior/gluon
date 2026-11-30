// Generated from the docstring of launcher/gluon: printed when no verb is given.
public let launcherUsage = #"""
Gluon launcher, adapted from Valve's `proton` script for macOS.

Usage: gluon <verb> <program> [args...]
Verbs: waitforexitandrun, run, runinprefix, getcompatpath, getnativepath.
Logging: WINEDEBUG defaults to "-all" (logging costs CPU); GLUON_LOG=1 keeps errors (err+all), GLUON_LOG=2 adds
fixme (stock Wine default). An explicit WINEDEBUG always wins. GLUON_LOG_FILE overrides the last-run.log path.
Graphics backends are chosen with GLUON_D3D9, GLUON_D3D11, GLUON_D3D12
(dxvk, dxmt, d3dmetal, vkd3d, wined3d). GLUON_ARCH=rosetta|fex selects x86 translation.
GLUON_NO_OVERLAY_SHIM=1 stops the launcher from setting NOTPROTON_OVERLAY_SHIM (Steam overlay shim).
APP_QUIRKS sets it for GL/wined3d titles (Guacamelee: the shim's GL hook cost fps and caused artifacts); GLUON_NO_QUIRKS=1
restores the shim there.
GLUON_OVERLAY_GLFIX=0 drops the overlay GL fix (cheap glBufferSubData for the Steam overlay on OpenGL games).
GLUON_DRY_RUN=1 (hidden, used by tests/launcher-parity.sh) prints the final environment, command line, working
directory and the prefix actions the launcher WOULD perform, and executes / modifies nothing.
GLUON_MSYNC=0 disables msync (WINEMSYNC=1 is the default).
Gluon.app's Settings are saved to $GLUON_APP_SUPPORT/settings.json (default ~/Library/Application Support/gluon) and
act as defaults for the overlay shim, msync and GLUON_LOG=1; an explicit environment variable always wins.
GLUON_NO_QUIRKS=1 skips every per-app quirk (APP_QUIRKS and the automatic D3D12 detection); set it in Steam launch options:
`GLUON_NO_QUIRKS=1 %command%`.
The Wine variant (share/gluon/variant: "cx" = CodeWeavers base, "upstream" = WineHQ Wine 11) is detected at start-up;
the upstream variant has no msync and no D3DMetal support (GLUON_D3D12=d3dmetal falls back, with a message).
"""#
