/// Usage text printed when no verb is given. The environment variables are documented in docs/CONFIGURATION.md.
let launcherUsage = #"""
Gluon launcher, adapted from Valve's `proton` script for macOS.

Usage: gluon <verb> <program> [args...]
Verbs: waitforexitandrun, run, runinprefix, getcompatpath, getnativepath.
Settings come from GLUON_* environment variables and Gluon.app's Settings; see docs/CONFIGURATION.md.
"""#
