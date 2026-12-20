/// Usage text printed when no verb is given. The environment variables are documented in docs/CONFIGURATION.md.
let launcherUsage = #"""
Gluon launcher, adapted from Valve's `proton` script for macOS.

Usage: gluon <verb> <program> [args...]
Verbs: waitforexitandrun, run, runinprefix, getcompatpath, getnativepath, and runprogram (Gluon.app's: opens a
Start menu shortcut or executable, given as a host path, in the game's Windows).
Runtime: GLUON_RUNTIME_ROOT, else runtimes/<variant> in Gluon's data folder, the variant coming from GLUON_VARIANT,
the game's choice in Gluon.app, its quirk or the default variant.
Settings come from GLUON_* environment variables and Gluon.app's Settings; see docs/CONFIGURATION.md.
"""#
