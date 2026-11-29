# Status

| Milestone | State |
|---|---|
| M0 Research & architecture | Docs written |
| M1 Wine build | Not started (blocked on build tools approval) |
| M2 Graphics | Not started |
| M3 Steam integration | Not started |
| M4 Smoke & docs | Not started |
| M5 Steam testing doc | Not started |

## User actions
- **Approve host tool installation.** Homebrew packages installed before the permission rule existed: `bison`, `flex`, `mingw-w64`, `ninja`, `pkgconf` (+ dependencies). Still needed and not yet installed: `cmake`, `meson`. Decide: keep and approve, or uninstall.
- Download Apple's Game Porting Toolkit with your own Apple ID and run `scripts/import-gptk.sh <path>` to enable D3DMetal.
- Manual validation in Steam.app (see `docs/TESTING-STEAM.md`, written in M5).
- Existing `/Applications/Steam.app/Contents/MacOS/notproton.dylib` was found; Gluon will not touch it.
