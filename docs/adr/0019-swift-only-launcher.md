# 0019 — Swift-only launcher; Python retired

- Status: Accepted (supersedes [0004](0004-python-launcher-with-embedded-python.md))
- Date: 2026-11-30

## Context and Problem Statement

The Python launcher forced the app to embed a CPython interpreter and left two implementations during the port. Python was
only ever a means to run Proton's design.

## Considered Options

- Keep Python and the embedded CPython.
- Port the launcher and `steam-compat-map` to Swift, check parity against the Python version, then delete it.

## Decision Outcome

Chosen option: "Swift only". `components/launcher` (`GluonKit` library, `gluon` and `steam-compat-map` executables) is the
only launcher. It was ported with a parity test against the Python launcher (602, later 733, cases), after which the Python
launcher, the parity test, the embedded interpreter, `gluon-cli` and `steam-compat-map.py` were removed, together with the
`--swift-launcher` switch. `scripts/install-launcher.sh` builds the launcher into `dist/gluon` and into the staged runtime;
the launcher is deliberately not an input of the runtime hash ([0021](0021-content-addressed-prebuilt-runtime.md)). Gluon's own
tooling has no Python; what remains is inside third-party submodules.

### Consequences

- Good: a smaller app (no interpreter), one language for the app and the launcher, self-contained unit tests.
- Bad: contributors need Swift to touch the launcher; the old parity oracle is gone.

## More Information

Commits `98391e9` and `3d70491`. [ARCHITECTURE.md](../ARCHITECTURE.md), [CONTRIBUTING.md](../../CONTRIBUTING.md).
